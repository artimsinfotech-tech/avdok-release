import 'dart:async';
import 'package:avdok/all_pages_and_component_tree/Encryption/e2ee_account_sections.dart';
import 'package:avdok/all_pages_and_component_tree/Settings/Common/plan_usage_panel.dart';
import 'package:avdok/services/plan_access.dart';
import 'package:avdok/Global/Components/trial_status_pill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../services/globals.dart';
import '../../../services/auth_services.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/file_viewer.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../all_pages_and_component_tree/Settings/Common/add_support.dart';
import '../../../all_pages_and_component_tree/Settings/Common/support_card.dart';
import '../../../all_pages_and_component_tree/Onboarding/Web/user_details_comp_common_child.dart';
import '../../../all_pages_and_component_tree/Onboarding/Web/firm_details_comp_common_child.dart';
import '../../../all_pages_and_component_tree/Onboarding/Common/onboarding_page.dart';
import '../../../all_pages_and_component_tree/Settings/Common/payment_history_card.dart';
import '../../../all_pages_and_component_tree/Settings/Common/subscription_list.dart';
import '../../../all_pages_and_component_tree/Settings/Common/selected_sub_summery.dart';
import '../../../models/subscription_model.dart';
import '../../../models/firm_model.dart';
import '../../../models/user_model.dart';
import '../Common/active_sessions_section.dart';
import '../Common/logs_section.dart';
import '../Common/app_updates_section.dart';
import '../Common/notification_section.dart';
import '../Common/admin_change_email.dart';
import '../Common/account_deletion.dart';
import '../Web/setup_or_update_pin.dart';
import '../../../Global/Components/unlock_by_pin.dart';

class SettingsWeb extends StatefulWidget {
  final String? initialTab;
  const SettingsWeb({super.key, this.initialTab});

  @override
  State<SettingsWeb> createState() => _SettingsWebState();
}

class _SettingsWebState extends State<SettingsWeb> {
  final ValueNotifier<int> _selectedIndex = ValueNotifier<int>(0);
  bool _isLoggingOut = false;

  late final Future<PackageInfo> _packageInfoFuture;

  final List<_TabItem> _tabs = const [
    _TabItem(icon: Icons.person_outline, label: 'Profile', adminOnly: true),
    _TabItem(icon: Icons.business_outlined, label: 'Firm', adminOnly: true),
    _TabItem(
      icon: Icons.card_membership_outlined,
      label: 'Subscription',
      adminOnly: true,
    ),
    _TabItem(icon: Icons.notifications_outlined, label: 'Notification'),
    _TabItem(icon: Icons.security_outlined, label: 'Security'),
    _TabItem(icon: Icons.history_rounded, label: 'Logs', adminOnly: true),
    _TabItem(
      icon: Icons.support_agent_outlined,
      label: 'Support',
      adminOnly: true,
    ),
    // Everyone: change password, account recovery, delete account. Change
    // Email and member approvals inside stay admin-only.
    _TabItem(icon: Icons.account_circle_outlined, label: 'Account'),
    _TabItem(icon: Icons.info_outline, label: 'App Info'),
  ];

  bool get _isAdmin {
    final user = Globals.userDetails;
    return user?.admin == true || user?.adminAdvocate == true;
  }

  List<_TabItem> get _visibleTabs =>
      _tabs.where((t) => !t.adminOnly || _isAdmin).toList();

  @override
  void initState() {
    super.initState();
    _packageInfoFuture = PackageInfo.fromPlatform();
    if (widget.initialTab != null) {
      final idx = _visibleTabs.indexWhere((t) => t.label == widget.initialTab);
      if (idx != -1) {
        _selectedIndex.value = idx;
      }
    }
  }

  @override
  void dispose() {
    _selectedIndex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Dialog(
      clipBehavior: Clip.antiAlias,
      backgroundColor: colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 900,
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        child: Column(
          children: [
            // ─── Header ───
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: colorScheme.outline.withValues(alpha: 0.8),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Text(
                    'Settings',
                    style: textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                    splashRadius: 20,
                  ),
                ],
              ),
            ),

            // ─── Body ───
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ─── Left Sidebar Tabs ───
                  SizedBox(
                    width: 220,
                    child: _buildSettingsSidebar(colorScheme),
                  ),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: colorScheme.outline.withValues(alpha: 0.8),
                  ),

                  // ─── Right Content ───
                  Expanded(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: ValueListenableBuilder<int>(
                        valueListenable: _selectedIndex,
                        builder: (context, selectedIndex, _) {
                          final visibleTabs = _visibleTabs;
                          if (selectedIndex >= visibleTabs.length) {
                            _selectedIndex.value = 0;
                          }
                          final tab = selectedIndex < visibleTabs.length
                              ? visibleTabs[selectedIndex]
                              : visibleTabs.first;
                          return SizedBox(
                            width: double.infinity,
                            child: _buildTabContent(tab),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSettingsSidebar(ColorScheme colorScheme) {
    return Container(
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.12),
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
        children: [
          for (var i = 0; i < _visibleTabs.length; i++)
            _buildSettingsSidebarItem(colorScheme, i, _visibleTabs[i]),
        ],
      ),
    );
  }

  Widget _buildTabContent(_TabItem tab) {
    switch (tab.label) {
      case 'Profile':
        return _buildProfileTab();
      case 'Firm':
        return _buildFirmTab();
      case 'Subscription':
        return _buildSubscriptionTab();
      case 'Notification':
        return _buildNotificationTab();
      case 'Security':
        return const _SecurityTabContent();
      case 'Logs':
        return const LogsSection();
      case 'Support':
        return _buildSupportTab();
      case 'Account':
        return _buildSecurityTab();
      case 'App Info':
        return _buildAppInfoTab();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildSettingsSidebarItem(
    ColorScheme colorScheme,
    int index,
    _TabItem tab,
  ) {
    return ValueListenableBuilder<int>(
      valueListenable: _selectedIndex,
      builder: (context, selectedIndex, _) {
        final isSelected = selectedIndex == index;
        return Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _selectedIndex.value = index,
              borderRadius: BorderRadius.circular(8),
              hoverColor: colorScheme.tertiary.withValues(alpha: 0.06),
              mouseCursor: SystemMouseCursors.click,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? colorScheme.tertiary.withValues(alpha: 0.08)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      tab.icon,
                      size: 18,
                      color: isSelected
                          ? colorScheme.tertiary
                          : colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        tab.label,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontWeight: isSelected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: isSelected
                              ? colorScheme.tertiary
                              : colorScheme.onSurface.withValues(alpha: 0.65),
                        ),
                      ),
                    ),
                    if (isSelected)
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: colorScheme.tertiary,
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ─── Profile Tab ───
  Widget _buildProfileTab() {
    return SingleChildScrollView(
      padding: EdgeInsets.all(24),
      child: UserDetailsCompCommonChild(hideHeading: true, prefill: true),
    );
  }

  // ─── Firm Tab ───
  Widget _buildFirmTab() {
    return SingleChildScrollView(
      padding: EdgeInsets.all(24),
      child: FirmDetailsCompCommonChild(hideHeading: true, prefill: true),
    );
  }

  // ─── Subscription Tab ───
  Widget _buildSubscriptionTab() {
    return const _SubscriptionTabContent();
  }

  // ─── Notification Tab ───
  Widget _buildNotificationTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: const NotificationSection(),
    );
  }

  // ─── Security Tab ───
  Widget _buildSecurityTab() {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Current User Info ──
          ValueListenableBuilder<UserModel?>(
            valueListenable: Globals.userDetailsListenable,
            builder: (context, user, _) {
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.12,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    // Profile image / initials
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: colorScheme.tertiary.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                        image:
                            user?.userImage != null &&
                                user!.userImage!.isNotEmpty
                            ? DecorationImage(
                                image: storageImageProvider(user.userImage!),
                                fit: BoxFit.cover,
                              )
                            : null,
                      ),
                      alignment: Alignment.center,
                      child: user?.userImage == null || user!.userImage!.isEmpty
                          ? Text(
                              _getInitials(user?.name ?? 'U'),
                              style: textTheme.titleMedium?.copyWith(
                                color: colorScheme.tertiary,
                                fontWeight: FontWeight.bold,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(width: 16),
                    // Name and email
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            user?.name ?? 'Unknown User',
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            user?.email ?? '',
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.55,
                              ),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    // Sign out icon button
                    _isLoggingOut
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                colorScheme.error,
                              ),
                            ),
                          )
                        : IconButton(
                            onPressed: () {
                              ConfirmationDialog.show(
                                context: context,
                                title: 'Sign Out',
                                message:
                                    'Are you sure you want to sign out from the app?',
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
                                          builder: (_) =>
                                              const OnboardingPage(),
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
                            icon: Icon(
                              Icons.logout_rounded,
                              color: colorScheme.error,
                              size: 22,
                            ),
                            tooltip: 'Sign Out',
                            splashRadius: 22,
                            mouseCursor: SystemMouseCursors.click,
                          ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 24),
          _buildSectionHeader(context, 'ACCOUNT'),
          ValueListenableBuilder<UserModel?>(
            valueListenable: Globals.userDetailsListenable,
            builder: (context, user, _) {
              return _buildSettingsGroup(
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
                  // Admins only; members too on Android / iOS, where the
                  // stores require in-app account deletion for every user.
                  if (user?.admin == true ||
                      user?.adminAdvocate == true ||
                      AccountDeletion.requiredOnThisPlatform) ...[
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
              );
            },
          ),
          const SizedBox(height: 24),
          // ACCOUNT RECOVERY (admins) and MEMBER APPROVALS (admins, and
          // members with the Login Approval permission).
          E2eeAccountSections(divider: _buildDivider),
          const SizedBox(height: 24),
          const ActiveSessionsSection(),
        ],
      ),
    );
  }

  String _getInitials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return 'U';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  // ─── Support Tab ───
  Widget _buildSupportTab() {
    return const _SupportTabContent();
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  // ─── App Info Tab ───
  Widget _buildAppInfoTab() {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
          // App updates, then the changelog (loaded 10 at a time)
          const AppUpdatesSection(),
          // Footer
          FutureBuilder<PackageInfo>(
            future: _packageInfoFuture,
            builder: (context, snapshot) {
              final version = snapshot.data?.version ?? '';
              return Center(
                child: Column(
                  children: [
                    Text(
                      'Avdok v$version',
                      textAlign: TextAlign.center,
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.4),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'End-to-end encrypted with AES-256',
                      textAlign: TextAlign.center,
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.4),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  // ─── Helper Widgets ───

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

  Widget _buildDivider(BuildContext context) {
    return Divider(
      height: 1,
      indent: 72,
      color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.2),
    );
  }
}

// ─── Subscription Tab Content ───

class _SubscriptionTabContent extends StatefulWidget {
  const _SubscriptionTabContent();

  @override
  State<_SubscriptionTabContent> createState() =>
      _SubscriptionTabContentState();
}

class _SubscriptionTabContentState extends State<_SubscriptionTabContent> {
  static const int _pageSize = 20;
  final SupabaseClient _supa = Supabase.instance.client;

  // Cached subscription from a network fetch (used as a fallback when the
  // global is not yet populated). When the global is available, it always wins
  // so the UI reacts to in-app updates immediately.
  Map<String, dynamic>? _subscriptionFetched;

  // Payment history state
  final List<Map<String, dynamic>> _payments = [];
  bool _loadingPayments = false;
  bool _hasMorePayments = true;
  int _paymentOffset = 0;
  late final ScrollController _paymentScrollController;
  RealtimeChannel? _paymentChannel;
  RealtimeChannel? _firmChannel;
  bool _attemptedFetch = false;

  @override
  void initState() {
    super.initState();
    _paymentScrollController = ScrollController()..addListener(_onScroll);
    // If the global is already populated, skip the network fetch entirely.
    if (Globals.subscriptionDetails == null) {
      _fetchSubscription();
    } else {
      _attemptedFetch = true;
    }
    _fetchPayments();
    _subscribeToPayments();
    _subscribeToFirm();
  }

  @override
  void dispose() {
    _paymentScrollController.removeListener(_onScroll);
    _paymentScrollController.dispose();
    _paymentChannel?.unsubscribe();
    _firmChannel?.unsubscribe();
    super.dispose();
  }

  void _subscribeToPayments() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    _paymentChannel = _supa
        .channel('payment_history_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'payment_history',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'firm_id',
            value: firmId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final newRow = payload.newRecord;
            if (newRow.isNotEmpty) {
              setState(() {
                _payments.insert(0, newRow);
                _paymentOffset++;
              });
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'payment_history',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'firm_id',
            value: firmId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final updated = payload.newRecord;
            if (updated.isEmpty) return;
            final id = updated['id'];
            setState(() {
              final idx = _payments.indexWhere((p) => p['id'] == id);
              if (idx != -1) _payments[idx] = updated;
            });
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'payment_history',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'firm_id',
            value: firmId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final id = payload.oldRecord['id'];
            if (id == null) return;
            setState(() {
              _payments.removeWhere((p) => p['id'] == id);
              _paymentOffset = _payments.length;
            });
          },
        )
        .subscribe();
  }

  void _subscribeToFirm() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    _firmChannel = _supa
        .channel('firm_subscription_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'firms',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: firmId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final updated = payload.newRecord;
            if (updated.isEmpty) return;
            try {
              final current = Globals.firmDetails;
              if (current == null) return;
              final newSubId = updated['subscription_id'] as String?;
              final merged = current.copyWith(
                subscriptionId: newSubId ?? current.subscriptionId,
                paidUptoDate: updated['paid_upto_date'] != null
                    ? DateTime.tryParse(updated['paid_upto_date'] as String)
                    : current.paidUptoDate,
                trialEndsAt: updated['trial_ends_at'] != null
                    ? DateTime.tryParse(
                        updated['trial_ends_at'] as String,
                      )?.toUtc()
                    : current.trialEndsAt,
              );
              Globals.firmDetails = merged;
              // If plan changed, refresh subscription details so UI
              // immediately reflects new plan name/limits.
              if (newSubId != null && newSubId != current.subscriptionId) {
                _supa
                    .from('subscriptions')
                    .select()
                    .eq('id', newSubId)
                    .maybeSingle()
                    .then((data) {
                      if (data != null) {
                        Globals.subscriptionDetails =
                            SubscriptionModel.fromJson(data);
                      }
                    });
              }
            } catch (e) {
              debugPrint('firm realtime patch failed: $e');
            }
          },
        )
        .subscribe();
  }

  /// Cancels the active Razorpay Subscription for this firm. The
  /// subscription runs out its current paid period and then stops
  void _onScroll() {
    if (_paymentScrollController.position.pixels >=
            _paymentScrollController.position.maxScrollExtent - 100 &&
        !_loadingPayments &&
        _hasMorePayments) {
      _fetchPayments();
    }
  }

  Future<void> _fetchSubscription() async {
    final subId = Globals.firmDetails?.subscriptionId;
    if (subId == null) {
      if (mounted) setState(() => _attemptedFetch = true);
      return;
    }
    try {
      final data = await _supa
          .from('subscriptions')
          .select()
          .eq('id', subId)
          .maybeSingle();
      if (mounted) {
        setState(() {
          _subscriptionFetched = data;
          _attemptedFetch = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _attemptedFetch = true);
    }
  }

  Future<void> _fetchPayments() async {
    if (_loadingPayments || !_hasMorePayments) return;
    setState(() => _loadingPayments = true);

    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      setState(() {
        _loadingPayments = false;
        _hasMorePayments = false;
      });
      return;
    }

    try {
      final data = await _supa
          .from('payment_history')
          .select('*, coupon_codes(coupon_id)')
          .eq('firm_id', firmId)
          .eq('row_deleted', false)
          .order('created_at', ascending: false)
          .range(_paymentOffset, _paymentOffset + _pageSize - 1);

      if (mounted) {
        setState(() {
          _payments.addAll(List<Map<String, dynamic>>.from(data));
          _paymentOffset += data.length;
          _hasMorePayments = data.length == _pageSize;
          _loadingPayments = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadingPayments = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Current Subscription Card ──
          // Reactively rebuilds whenever the global subscription or firm
          // details change, so updates from anywhere in the app flow through
          // without needing to reopen the settings dialog.
          ValueListenableBuilder<SubscriptionModel?>(
            valueListenable: Globals.subscriptionDetailsListenable,
            builder: (context, sub, _) {
              return ValueListenableBuilder<FirmModel?>(
                valueListenable: Globals.firmDetailsListenable,
                builder: (context, firm, _) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionLabel(textTheme, colorScheme, 'CURRENT PLAN'),
                      const SizedBox(height: 8),
                      _buildSubscriptionCard(colorScheme, textTheme),
                      const SizedBox(height: 32),
                    ],
                  );
                },
              );
            },
          ),

          // ── Usage (admins) ──
          const PlanUsagePanel(),

          // ── Payment History ──
          _sectionLabel(textTheme, colorScheme, 'PAYMENT HISTORY'),
          const SizedBox(height: 8),
          _buildPaymentHistory(colorScheme, textTheme),
        ],
      ),
    );
  }

  // Returns the currently-active subscription map for the UI, preferring the
  // live global (so updates from anywhere in the app re-render this tab
  // immediately) and falling back to the cached network-fetched value.
  Map<String, dynamic>? _activeSubscriptionMap() {
    final global = Globals.subscriptionDetails;
    if (global != null) {
      return {
        'subscription_name': global.subscriptionName,
        'monthly_price_without_gst': global.monthlyPriceWithoutGst,
        'yearly_price_without_gst': global.yearlyPriceWithoutGst,
        'max_active_employee_user': global.maxActiveEmployeeUser,
        'max_cases': global.maxCases,
        'max_invoice': global.maxInvoice,
        'storage_size': global.storageSize,
        'max_expence_record': global.maxExpenceRecord,
        'max_data_backup_of_finantial_year':
            global.maxDataBackupOfFinantialYear,
        'max_days_log': global.maxDaysLog,
        'max_emails_per_month': global.maxEmailsPerMonth,
      };
    }
    return _subscriptionFetched;
  }

  // ── Subscription Card ──
  Widget _buildSubscriptionCard(ColorScheme colorScheme, TextTheme textTheme) {
    // Prefer the live global value so updates propagate immediately.
    final sub = _activeSubscriptionMap();
    final planName = (sub?['subscription_name'] as String?) ?? 'No Active Plan';

    if (sub == null && !_attemptedFetch) {
      return Container(
        height: 180,
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
        ),
        child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    final maxEmployees =
        (sub?['max_active_employee_user'] as num?)?.toInt() ?? 0;
    final maxCases = (sub?['max_cases'] as num?)?.toInt() ?? 0;
    final maxInvoice = (sub?['max_invoice'] as num?)?.toInt() ?? 0;
    final storageSize = (sub?['storage_size'] as num?)?.toInt() ?? 0;
    final maxExpence = (sub?['max_expence_record'] as num?)?.toInt() ?? 0;
    final maxBackup =
        (sub?['max_data_backup_of_finantial_year'] as num?)?.toInt() ?? 0;
    final maxDaysLog = (sub?['max_days_log'] as num?)?.toInt() ?? 0;
    final maxEmails = (sub?['max_emails_per_month'] as num?)?.toInt() ?? 0;

    final accentColor = colorScheme.onSurface;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accentColor.withValues(alpha: 0.45)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header band with plan identity
            Container(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    accentColor.withValues(alpha: 0.16),
                    accentColor.withValues(alpha: 0.04),
                  ],
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: accentColor,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.workspace_premium_rounded,
                      color: colorScheme.surface,
                      size: 28,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                planName,
                                style: textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (sub != null)
                              ValueListenableBuilder<FirmModel?>(
                                valueListenable: Globals.firmDetailsListenable,
                                builder: (context, firm, _) {
                                  final paidUpto = firm?.paidUptoDate;
                                  if (paidUpto == null) {
                                    return const TrialStatusPill();
                                  }
                                  final now = DateTime.now();
                                  final todayDate = DateTime(
                                    now.year,
                                    now.month,
                                    now.day,
                                  );
                                  final paidUptoDate = DateTime(
                                    paidUpto.year,
                                    paidUpto.month,
                                    paidUpto.day,
                                  );
                                  final isExpired = todayDate.isAfter(
                                    paidUptoDate,
                                  );
                                  final daysUntilExpiry = paidUptoDate
                                      .difference(todayDate)
                                      .inDays;
                                  final color = isExpired
                                      ? Colors.red.shade600
                                      : Colors.green.shade600;

                                  String? expiryText;
                                  if (!isExpired && daysUntilExpiry <= 5) {
                                    expiryText = switch (daysUntilExpiry) {
                                      0 => 'Will expire today',
                                      1 => 'Will expire tomorrow',
                                      _ =>
                                        'Will expire in $daysUntilExpiry days',
                                    };
                                  }

                                  return Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: color,
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              isExpired
                                                  ? Icons.cancel_rounded
                                                  : Icons.check_rounded,
                                              size: 11,
                                              color: Colors.white,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              isExpired ? 'Expired' : 'Active',
                                              style: textTheme.labelSmall
                                                  ?.copyWith(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 10,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (expiryText != null) ...[
                                        const SizedBox(height: 4),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colorScheme.error,
                                            borderRadius: BorderRadius.circular(
                                              999,
                                            ),
                                          ),
                                          child: Text(
                                            expiryText,
                                            style: textTheme.labelSmall
                                                ?.copyWith(
                                                  color: Colors.white,
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 10,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  );
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ValueListenableBuilder<FirmModel?>(
                          valueListenable: Globals.firmDetailsListenable,
                          builder: (context, firm, _) {
                            final paidUpto = firm?.paidUptoDate;
                            if (paidUpto == null) {
                              return const TrialStatusPill(compact: false);
                            }
                            final tertiary = colorScheme.tertiary;
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: tertiary.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: tertiary.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.event_rounded,
                                    size: 14,
                                    color: tertiary,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Expires on ${DateFormat('dd MMM yyyy').format(paidUpto)}',
                                    style: textTheme.labelSmall?.copyWith(
                                      color: tertiary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (sub != null) ...[
              // Body with feature pills
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final chipWidth = (constraints.maxWidth - 16) / 3;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            SizedBox(
                              width: chipWidth,
                              child: _buildLimitChip(
                                colorScheme,
                                textTheme,
                                accentColor,
                                Icons.people_outline_rounded,
                                'Active Employees',
                                '$maxEmployees',
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: chipWidth,
                              child: _buildLimitChip(
                                colorScheme,
                                textTheme,
                                accentColor,
                                Icons.gavel_rounded,
                                'Cases',
                                maxCases > 0 ? '$maxCases' : 'Unlimited',
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: chipWidth,
                              child: _buildLimitChip(
                                colorScheme,
                                textTheme,
                                accentColor,
                                Icons.receipt_long_rounded,
                                'Invoices Per FY',
                                '$maxInvoice',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            SizedBox(
                              width: chipWidth,
                              child: _buildLimitChip(
                                colorScheme,
                                textTheme,
                                accentColor,
                                Icons.cloud_outlined,
                                'Storage',
                                _formatBytes(storageSize),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: chipWidth,
                              child: _buildLimitChip(
                                colorScheme,
                                textTheme,
                                accentColor,
                                Icons.money_off_csred_outlined,
                                'Expenses Per FY',
                                '$maxExpence',
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: chipWidth,
                              child: _buildLimitChip(
                                colorScheme,
                                textTheme,
                                accentColor,
                                Icons.backup_outlined,
                                'FY Backups',
                                '$maxBackup Fin. Year${maxBackup == 1 ? '' : 's'}',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            SizedBox(
                              width: chipWidth,
                              child: _buildLimitChip(
                                colorScheme,
                                textTheme,
                                accentColor,
                                Icons.history_rounded,
                                'Log Days',
                                '$maxDaysLog',
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: chipWidth,
                              child: _buildLimitChip(
                                colorScheme,
                                textTheme,
                                accentColor,
                                Icons.mail_outline_rounded,
                                'Emails Per Month',
                                maxEmails > 0 ? '$maxEmails' : 'Unlimited',
                              ),
                            ),
                            const SizedBox(width: 8),
                            // Every plan; USB-token signing is desktop only.
                            SizedBox(
                              width: chipWidth,
                              child: _buildLimitChip(
                                colorScheme,
                                textTheme,
                                accentColor,
                                Icons.draw_rounded,
                                'Digital Signature',
                                'Windows & Mac only',
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
              // Footer with Manage / Upgrade CTA + subscription status /
              // billing dates + Cancel. Wrapped in a ValueListenableBuilder
              // on Globals.firmDetailsListenable so the status badge and
              // dates update the moment the webhook changes the firm row.
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
                child: ValueListenableBuilder<FirmModel?>(
                  valueListenable: Globals.firmDetailsListenable,
                  builder: (context, firm, _) {
                    final sub = Globals.subscriptionDetails;
                    final paidUpto = firm?.paidUptoDate;
                    final isYearlyRenewal =
                        paidUpto != null &&
                        paidUpto.difference(DateTime.now()).inDays > 60;
                    final renewCycle = isYearlyRenewal ? 'yearly' : 'monthly';

                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: accentColor.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: accentColor.withValues(alpha: 0.2),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                                color: accentColor,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Prepaid subscription — you will need to recharge manually once your current cycle ends. This plan does not auto-renew.',
                                  style: textTheme.labelSmall?.copyWith(
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.75,
                                    ),
                                    fontWeight: FontWeight.w500,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: SizedBox(
                                height: 44,
                                child: ElevatedButton.icon(
                                  onPressed: () =>
                                      showSubscriptionListDialog(context),
                                  icon: const Icon(
                                    Icons.swap_horiz_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    PlanAccess.isTrialFirm(firm)
                                        ? 'Choose a Plan'
                                        : 'Change Plan',
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: accentColor,
                                    foregroundColor: colorScheme.surface,
                                    elevation: 0,
                                    shadowColor: Colors.transparent,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            // Nothing to renew while on the free trial.
                            if (sub != null &&
                                !PlanAccess.isTrialFirm(firm) &&
                                (sub.monthlyPriceWithoutGst > 0 ||
                                    sub.yearlyPriceWithoutGst > 0)) ...[
                              const SizedBox(width: 12),
                              Expanded(
                                child: SizedBox(
                                  height: 44,
                                  child: OutlinedButton.icon(
                                    onPressed: () {
                                      showSelectedSubSummeryDialog(
                                        context,
                                        sub,
                                        lockedBillingCycle: renewCycle,
                                      );
                                    },
                                    icon: const Icon(
                                      Icons.refresh_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      paidUpto != null &&
                                              !DateTime(
                                                DateTime.now().year,
                                                DateTime.now().month,
                                                DateTime.now().day,
                                              ).isAfter(
                                                DateTime(
                                                  paidUpto.year,
                                                  paidUpto.month,
                                                  paidUpto.day,
                                                ),
                                              )
                                          ? 'Renew for next ${renewCycle == 'yearly' ? 'year' : 'month'}'
                                          : 'Renew',
                                    ),
                                    style:
                                        OutlinedButton.styleFrom(
                                          side: BorderSide(
                                            color: accentColor.withValues(
                                              alpha: 0.4,
                                            ),
                                          ),
                                          foregroundColor: accentColor,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                        ).copyWith(
                                          mouseCursor: WidgetStateProperty.all(
                                            SystemMouseCursors.click,
                                          ),
                                        ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildLimitChip(
    ColorScheme colorScheme,
    TextTheme textTheme,
    Color accentColor,
    IconData icon,
    String label,
    String value,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: accentColor.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accentColor.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 16, color: accentColor),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 1),
                Text(
                  label,
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Payment History ──
  Widget _buildPaymentHistory(ColorScheme colorScheme, TextTheme textTheme) {
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          if (_payments.isEmpty && !_loadingPayments)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: Column(
                  children: [
                    Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest.withValues(
                          alpha: 0.4,
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.receipt_long_rounded,
                        size: 30,
                        color: colorScheme.onSurface.withValues(alpha: 0.2),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'No payment history found',
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.45),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Payments will appear here once a subscription is purchased',
                      style: textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.3),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ...List.generate(_payments.length, (i) {
              return PaymentHistoryCard(
                entry: PaymentHistoryEntry.fromMap(_payments[i]),
                index: i,
                onPaymentUpdated: _fetchPayments,
              );
            }),

          // Loading indicator
          if (_loadingPayments)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    final i = (bytes == 0) ? 0 : (bytes.bitLength / 10).floor();
    final value = bytes / (1 << (i * 10));
    return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${suffixes[i]}';
  }

  Widget _sectionLabel(
    TextTheme textTheme,
    ColorScheme colorScheme,
    String title,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, left: 4),
      child: Text(
        title,
        style: textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
          color: colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

// ─── Support Tab Content ───

class _SupportTabContent extends StatefulWidget {
  const _SupportTabContent();

  @override
  State<_SupportTabContent> createState() => _SupportTabContentState();
}

class _SupportTabContentState extends State<_SupportTabContent> {
  final SupabaseClient _supa = Supabase.instance.client;

  // Ticket history
  final List<Map<String, dynamic>> _tickets = [];
  bool _loadingTickets = true;
  bool _hasMoreTickets = true;
  int _ticketOffset = 0;
  static const int _pageSize = 20;
  RealtimeChannel? _ticketChannel;

  @override
  void initState() {
    super.initState();
    _fetchTickets();
    _subscribeToTickets();
  }

  @override
  void dispose() {
    _ticketChannel?.unsubscribe();
    super.dispose();
  }

  void _subscribeToTickets() {
    final userId = _supa.auth.currentUser?.id;
    if (userId == null) return;

    _ticketChannel = _supa
        .channel('support_tickets_realtime')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'support_tickets',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final newRow = payload.newRecord;
            if (newRow.isNotEmpty) {
              setState(() {
                _tickets.insert(0, newRow);
                _ticketOffset++;
              });
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'support_tickets',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final updatedRow = payload.newRecord;
            if (updatedRow.isNotEmpty) {
              final id = updatedRow['id'] as String?;
              if (id != null) {
                setState(() {
                  final idx = _tickets.indexWhere((t) => t['id'] == id);
                  if (idx != -1) {
                    _tickets[idx] = updatedRow;
                  }
                });
              }
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'support_tickets',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (payload) {
            if (!mounted) return;
            final oldRow = payload.oldRecord;
            if (oldRow.isNotEmpty) {
              final id = oldRow['id'] as String?;
              if (id != null) {
                setState(() {
                  _tickets.removeWhere((t) => t['id'] == id);
                  _ticketOffset--;
                });
              }
            }
          },
        )
        .subscribe();
  }

  Future<void> _deleteTicket(String ticketId) async {
    try {
      await _supa
          .from('support_tickets')
          .update({'row_deleted': true})
          .eq('id', ticketId);
      if (mounted) {
        setState(() {
          _tickets.removeWhere((t) => t['id'] == ticketId);
        });
      }
    } catch (_) {}
  }

  Future<void> _fetchTickets() async {
    if (!_hasMoreTickets) return;
    final userId = _supa.auth.currentUser?.id;
    if (userId == null) {
      setState(() => _loadingTickets = false);
      return;
    }

    try {
      final data = await _supa
          .from('support_tickets')
          .select()
          .eq('user_id', userId)
          .eq('row_deleted', false)
          .order('created_at', ascending: false)
          .range(_ticketOffset, _ticketOffset + _pageSize - 1);

      if (mounted) {
        setState(() {
          _tickets.addAll(List<Map<String, dynamic>>.from(data));
          _ticketOffset += data.length;
          _hasMoreTickets = data.length == _pageSize;
          _loadingTickets = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loadingTickets = false);
    }
  }

  Future<void> _openNewTicketDialog() async {
    await AddSupportDialog.show(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header row with New Ticket button ──
          Row(
            children: [
              Expanded(
                child: _sectionLabel(textTheme, colorScheme, 'SUPPORT TICKETS'),
              ),
              ElevatedButton.icon(
                onPressed: _openNewTicketDialog,
                style: ElevatedButton.styleFrom(
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.onPrimary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.add_rounded, size: 20),
                label: const Text(
                  'New Ticket',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          // ── Ticket History ──
          _buildTicketList(colorScheme, textTheme),
        ],
      ),
    );
  }

  Widget _buildTicketList(ColorScheme colorScheme, TextTheme textTheme) {
    if (_loadingTickets) {
      return Container(
        height: 180,
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
        ),
        child: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    if (_tickets.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 48),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.2)),
        ),
        child: Column(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.4,
                ),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.support_agent_rounded,
                size: 30,
                color: colorScheme.onSurface.withValues(alpha: 0.2),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'No support tickets yet',
              style: textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.45),
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Submit a ticket and we\'ll get back to you',
              style: textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.3),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < _tickets.length; i++)
          SupportCard(
            ticket: _tickets[i],
            index: i,
            onDelete: () => _deleteTicket(_tickets[i]['id'] as String),
          ),
      ],
    );
  }

  Widget _sectionLabel(
    TextTheme textTheme,
    ColorScheme colorScheme,
    String title,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 0, left: 4),
      child: Text(
        title,
        style: textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
          color: colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

// ─── Security Tab Content ───

class _SecurityTabContent extends StatefulWidget {
  const _SecurityTabContent();

  @override
  State<_SecurityTabContent> createState() => _SecurityTabContentState();
}

class _SecurityTabContentState extends State<_SecurityTabContent> {
  final SupabaseClient _supa = Supabase.instance.client;

  bool _isPinSet = false;
  double _screenTimeoutMinutes = 15;
  bool _requirePinOnLogin = false;
  RealtimeChannel? _userSecurityChannel;

  @override
  void initState() {
    super.initState();
    _syncFromUser(Globals.userDetails, notify: false);
    Globals.userDetailsListenable.addListener(_handleGlobalUserChanged);
    _subscribeToUserSecurity();
    _loadRequirePinOnLogin();
  }

  String? get _currentUserId =>
      _supa.auth.currentUser?.id ?? Globals.userDetails?.userId;

  Future<void> _loadRequirePinOnLogin() async {
    final userId = _currentUserId;
    if (userId == null || userId.isEmpty) return;
    final value = await UnlockByPin.isPinRequiredOnLogin(userId);
    if (mounted && value != _requirePinOnLogin) {
      setState(() => _requirePinOnLogin = value);
    }
  }

  Future<void> _setRequirePinOnLogin(bool value) async {
    final userId = _currentUserId;
    if (userId == null || userId.isEmpty) return;
    setState(() => _requirePinOnLogin = value);
    await UnlockByPin.setPinRequiredOnLogin(userId, value);
    ToastService.show(
      value
          ? 'Avdok will ask for your PIN after every login'
          : 'Avdok will not ask for your PIN after login',
      type: ToastType.success,
    );
  }

  @override
  void dispose() {
    Globals.userDetailsListenable.removeListener(_handleGlobalUserChanged);
    _userSecurityChannel?.unsubscribe();
    super.dispose();
  }

  void _handleGlobalUserChanged() {
    _syncFromUser(Globals.userDetails);
  }

  void _syncFromUser(UserModel? user, {bool notify = true}) {
    final isPinSet = user?.hasPin ?? false;
    final timeout = (user?.screenTimeout ?? 15).clamp(5, 30).toDouble();
    if (_isPinSet == isPinSet && _screenTimeoutMinutes == timeout) return;

    if (notify && mounted) {
      setState(() {
        _isPinSet = isPinSet;
        _screenTimeoutMinutes = timeout;
      });
    } else {
      _isPinSet = isPinSet;
      _screenTimeoutMinutes = timeout;
    }
  }

  void _subscribeToUserSecurity() {
    final userId = _supa.auth.currentUser?.id ?? Globals.userDetails?.userId;
    if (userId == null || userId.isEmpty) return;

    _userSecurityChannel = _supa
        .channel('settings_user_security_$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'users',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (payload) {
            final row = payload.newRecord;
            if (row.isEmpty || row['user_id'] != userId) return;
            try {
              Globals.userDetails = UserModel.fromJson(row);
            } catch (error) {
              debugPrint('Failed to apply realtime security update: $error');
            }
          },
        )
        .subscribe();
  }

  void _updateScreenTimeout(int minutes) async {
    if (!Globals.checkInternetWithToast()) return;
    final user = Globals.userDetails;
    if (user == null) {
      ToastService.show('User not found', type: ToastType.error);
      return;
    }

    try {
      final updatedUsers = await _supa
          .from('users')
          .update({
            'screen_timeout': minutes,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('user_id', user.userId ?? '')
          .select();

      if (updatedUsers.isEmpty) {
        throw StateError('Could not find your user profile.');
      }

      Globals.userDetails = UserModel.fromJson(updatedUsers.first);

      ToastService.show(
        'Screen timeout updated to $minutes minutes',
        type: ToastType.success,
      );
    } catch (e) {
      debugPrint('Failed to update screen timeout: $e');
      ToastService.show(
        'Failed to update screen timeout',
        type: ToastType.error,
      );
    }
  }

  void _showSetupPinDialog() {
    if (!Globals.checkInternetWithToast()) return;
    final user = Globals.userDetails;
    if (user == null) {
      ToastService.show('User not found', type: ToastType.error);
      return;
    }

    SetupOrUpdatePinDialog.show(
      context: context,
      userId: user.userId ?? '',
      userEmail: user.email ?? '',
      isUpdateMode: _isPinSet,
      onPinUpdated: () {
        _syncFromUser(Globals.userDetails);
      },
    );
  }

  void _showChangePinDialog() {
    _showSetupPinDialog();
  }

  void _showRemovePinConfirmation() {
    if (!Globals.checkInternetWithToast()) return;
    ConfirmationDialog.show(
      context: context,
      title: 'Remove PIN',
      message:
          'Are you sure you want to remove your PIN? This will disable PIN protection.',
      confirmText: 'Remove PIN',
      isDestructive: true,
      icon: Icons.lock_open_rounded,
      onConfirm: () {
        final user = Globals.userDetails;
        if (user == null || user.userId == null || user.userId!.isEmpty) {
          ToastService.show('User not found', type: ToastType.error);
          return;
        }

        PinRemovalVerificationDialog.show(
          context: context,
          userId: user.userId!,
          userEmail: user.email ?? '',
          onPinRemoved: () {
            _syncFromUser(Globals.userDetails);
            // No PIN, nothing to ask for: drop the option too.
            final userId = _currentUserId;
            if (userId != null && userId.isNotEmpty) {
              unawaited(UnlockByPin.setPinRequiredOnLogin(userId, false));
            }
            if (mounted) setState(() => _requirePinOnLogin = false);
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── PIN Setup Section ──
          _sectionLabel(textTheme, colorScheme, 'PIN PROTECTION'),
          const SizedBox(height: 8),
          _buildPinSection(colorScheme, textTheme),
          if (_isPinSet) ...[
            const SizedBox(height: 32),
            // ── Ask for PIN after login ──
            _sectionLabel(textTheme, colorScheme, 'LOGIN'),
            const SizedBox(height: 8),
            _buildPinOnLoginSection(colorScheme, textTheme),
            const SizedBox(height: 32),
            // ── Screen Timeout Section ──
            _sectionLabel(textTheme, colorScheme, 'SCREEN TIMEOUT'),
            const SizedBox(height: 8),
            _buildScreenTimeoutSection(colorScheme, textTheme),
          ],
        ],
      ),
    );
  }

  Widget _buildPinSection(ColorScheme colorScheme, TextTheme textTheme) {
    if (!_isPinSet) {
      // PIN not set - show setup card
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.4)),
        ),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: colorScheme.tertiary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                Icons.lock_outline_rounded,
                color: colorScheme.tertiary,
                size: 28,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Setup PIN',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Add an extra layer of security to your account',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            ElevatedButton.icon(
              onPressed: _showSetupPinDialog,
              style: ElevatedButton.styleFrom(
                backgroundColor: colorScheme.primary,
                foregroundColor: colorScheme.onPrimary,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text(
                'Setup PIN',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );
    } else {
      // PIN is set - show manage options
      return Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colorScheme.outline.withValues(alpha: 0.4)),
        ),
        child: Column(
          children: [
            // Status indicator
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.green.withValues(alpha: 0.08),
                    Colors.green.withValues(alpha: 0.02),
                  ],
                ),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(19),
                  topRight: Radius.circular(19),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.lock_rounded,
                      color: Colors.green.shade700,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'PIN Enabled',
                              style: textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.green.shade600,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Active',
                                style: textTheme.labelSmall?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Your account is protected with a PIN',
                          style: textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              color: colorScheme.outline.withValues(alpha: 0.2),
            ),
            // Change PIN option
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _showChangePinDialog,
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
                        child: Icon(
                          Icons.edit_rounded,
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
                              'Change PIN',
                              style: textTheme.bodyLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Update your security PIN',
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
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
            ),
            Divider(
              height: 1,
              indent: 72,
              color: colorScheme.outline.withValues(alpha: 0.2),
            ),
            // Remove PIN option
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _showRemovePinConfirmation,
                mouseCursor: SystemMouseCursors.click,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colorScheme.error.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.lock_open_rounded,
                          size: 20,
                          color: colorScheme.error,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Remove PIN',
                              style: textTheme.bodyLarge?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: colorScheme.error,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Disable PIN protection',
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: colorScheme.error.withValues(alpha: 0.6),
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
  }

  Widget _buildPinOnLoginSection(ColorScheme colorScheme, TextTheme textTheme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: colorScheme.tertiary.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.login_rounded,
              color: colorScheme.tertiary,
              size: 24,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ask for PIN after every login',
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'After signing in, the app locks until you enter your PIN, '
                  'just like the inactivity lock. Applies to this device.',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Switch(value: _requirePinOnLogin, onChanged: _setRequirePinOnLogin),
        ],
      ),
    );
  }

  Widget _buildScreenTimeoutSection(
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: colorScheme.tertiary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.timer_outlined,
                  color: colorScheme.tertiary,
                  size: 24,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Auto-lock Timeout',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Lock the app after period of inactivity',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.tertiary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: colorScheme.tertiary.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  '${_screenTimeoutMinutes.toInt()} min',
                  style: textTheme.labelMedium?.copyWith(
                    color: colorScheme.tertiary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          // Slider + presets react to connectivity: they are disabled while
          // offline, and interacting with them shows a "no internet" toast.
          ValueListenableBuilder<bool>(
            valueListenable: Globals.internet,
            builder: (context, isOnline, _) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Tapping the disabled slider still surfaces the toast.
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: isOnline ? null : Globals.checkInternetWithToast,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: isOnline
                            ? colorScheme.tertiary
                            : colorScheme.outline,
                        inactiveTrackColor: colorScheme.outline.withValues(
                          alpha: 0.3,
                        ),
                        thumbColor: isOnline
                            ? colorScheme.tertiary
                            : colorScheme.outline,
                        overlayColor: colorScheme.tertiary.withValues(
                          alpha: 0.1,
                        ),
                        trackHeight: 6,
                      ),
                      child: Slider(
                        value: _screenTimeoutMinutes,
                        min: 5,
                        max: 30,
                        divisions: 25,
                        onChanged: isOnline
                            ? (value) {
                                setState(() => _screenTimeoutMinutes = value);
                              }
                            : null,
                        onChangeEnd: isOnline
                            ? (value) {
                                _updateScreenTimeout(value.toInt());
                              }
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Min/Max labels
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '5 min',
                        style: textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                      Text(
                        '30 min',
                        style: textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // Quick preset buttons
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [5, 10, 15, 20, 25, 30].map((min) {
                      final isSelected = _screenTimeoutMinutes.toInt() == min;
                      return Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: isOnline
                              ? () {
                                  setState(
                                    () =>
                                        _screenTimeoutMinutes = min.toDouble(),
                                  );
                                  _updateScreenTimeout(min);
                                }
                              : Globals.checkInternetWithToast,
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? (isOnline
                                        ? colorScheme.tertiary.withValues(
                                            alpha: 0.15,
                                          )
                                        : colorScheme.outline.withValues(
                                            alpha: 0.15,
                                          ))
                                  : colorScheme.surfaceContainerHighest
                                        .withValues(alpha: 0.3),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isSelected
                                    ? (isOnline
                                          ? colorScheme.tertiary.withValues(
                                              alpha: 0.5,
                                            )
                                          : colorScheme.outline.withValues(
                                              alpha: 0.5,
                                            ))
                                    : colorScheme.outline.withValues(
                                        alpha: 0.3,
                                      ),
                              ),
                            ),
                            child: Text(
                              '$min min',
                              style: textTheme.labelMedium?.copyWith(
                                color: isSelected
                                    ? (isOnline
                                          ? colorScheme.tertiary
                                          : colorScheme.onSurface.withValues(
                                              alpha: 0.5,
                                            ))
                                    : colorScheme.onSurface.withValues(
                                        alpha: 0.7,
                                      ),
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(
    TextTheme textTheme,
    ColorScheme colorScheme,
    String title,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, left: 4),
      child: Text(
        title,
        style: textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
          color: colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

// ─── Setup PIN Dialog ───

class _SetupPinDialog extends StatefulWidget {
  final bool isChangeMode;
  final void Function(String pin) onPinSet;

  const _SetupPinDialog({required this.isChangeMode, required this.onPinSet});

  @override
  State<_SetupPinDialog> createState() => _SetupPinDialogState();
}

class _SetupPinDialogState extends State<_SetupPinDialog> {
  final List<TextEditingController> _controllers = List.generate(
    4,
    (_) => TextEditingController(),
  );
  final List<FocusNode> _focusNodes = List.generate(4, (_) => FocusNode());
  String _errorText = '';

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    for (final focusNode in _focusNodes) {
      focusNode.dispose();
    }
    super.dispose();
  }

  String _getPin() => _controllers.map((c) => c.text).join();

  bool _isPinComplete() => _getPin().length == 4;

  void _onSubmit() {
    final pin = _getPin();
    if (pin.length != 4) {
      setState(() => _errorText = 'Please enter a 4-digit PIN');
      return;
    }
    if (pin == '1234' || pin == '0000' || pin == '1111') {
      setState(() => _errorText = 'Please choose a stronger PIN');
      return;
    }
    widget.onPinSet(pin);
    Navigator.of(context).pop();
    if (!widget.isChangeMode) {
      ToastService.show('PIN setup complete', type: ToastType.success);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Dialog(
      backgroundColor: colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: colorScheme.tertiary.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  widget.isChangeMode
                      ? Icons.edit_rounded
                      : Icons.lock_outline_rounded,
                  color: colorScheme.tertiary,
                  size: 32,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                widget.isChangeMode ? 'Change PIN' : 'Setup PIN',
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.isChangeMode
                    ? 'Enter a new 4-digit PIN'
                    : 'Enter a 4-digit PIN to secure your account',
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
              const SizedBox(height: 28),
              // PIN input fields
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(4, (index) {
                  return Padding(
                    padding: EdgeInsets.only(left: index == 0 ? 0 : 12),
                    child: SizedBox(
                      width: 56,
                      height: 64,
                      child: TextField(
                        selectAllOnFocus: false,
                        controller: _controllers[index],
                        focusNode: _focusNodes[index],
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        maxLength: 1,
                        obscureText: true,
                        obscuringCharacter: '●',
                        style: textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        decoration: InputDecoration(
                          counterText: '',
                          filled: true,
                          fillColor: colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.3),
                          contentPadding: EdgeInsets.zero,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: _errorText.isNotEmpty
                                  ? colorScheme.error
                                  : colorScheme.outline.withValues(alpha: 0.4),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: _errorText.isNotEmpty
                                  ? colorScheme.error
                                  : colorScheme.outline.withValues(alpha: 0.4),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: _errorText.isNotEmpty
                                  ? colorScheme.error
                                  : colorScheme.tertiary,
                              width: 2,
                            ),
                          ),
                        ),
                        onChanged: (value) {
                          setState(() => _errorText = '');
                          if (value.isNotEmpty && index < 3) {
                            _focusNodes[index + 1].requestFocus();
                          } else if (value.isEmpty && index > 0) {
                            _focusNodes[index - 1].requestFocus();
                          }
                        },
                      ),
                    ),
                  );
                }),
              ),
              if (_errorText.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  _errorText,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 28),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        side: BorderSide(
                          color: colorScheme.outline.withValues(alpha: 0.4),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _isPinComplete() ? _onSubmit : null,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        backgroundColor: colorScheme.tertiary,
                        foregroundColor: colorScheme.onTertiary,
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        disabledBackgroundColor: colorScheme.outline.withValues(
                          alpha: 0.3,
                        ),
                        disabledForegroundColor: colorScheme.onSurface
                            .withValues(alpha: 0.4),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(widget.isChangeMode ? 'Update' : 'Setup'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TabItem {
  final IconData icon;
  final String label;
  final bool adminOnly;
  const _TabItem({
    required this.icon,
    required this.label,
    this.adminOnly = false,
  });
}

/// Shows the Settings Web dialog (non-dismissible).
void showSettingsWebDialog(BuildContext context, {String? initialTab}) {
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (context) => SettingsWeb(initialTab: initialTab),
  );
}
