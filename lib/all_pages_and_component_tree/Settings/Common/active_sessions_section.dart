import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../services/session_service.dart';

/// "Active sessions" list for Settings → Account: every device signed in to
/// this account, with IP, location and last-used time, and a sign-out action
/// for each device other than the one in use.
class ActiveSessionsSection extends StatefulWidget {
  const ActiveSessionsSection({super.key});

  @override
  State<ActiveSessionsSection> createState() => _ActiveSessionsSectionState();
}

class _ActiveSessionsSectionState extends State<ActiveSessionsSection> {
  List<UserSession>? _sessions;
  bool _loading = true;
  bool _failed = false;
  final Set<String> _signingOut = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      // Make sure this device carries a proper name before listing it.
      await SessionService.registerCurrentDevice();
      final sessions = await SessionService.fetchSessions();
      if (!mounted) return;
      setState(() {
        _sessions = sessions;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Load sessions failed: $e');
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  void _confirmSignOut(UserSession session) {
    ConfirmationDialog.show(
      context: context,
      title: 'Sign out device',
      message:
          'Sign out ${session.deviceName}? It will need to log in again to '
          'access this account.',
      confirmText: 'Sign Out',
      isDestructive: true,
      icon: Icons.logout_rounded,
      onConfirm: () => _signOut(session),
    );
  }

  Future<void> _signOut(UserSession session) async {
    if (mounted) setState(() => _signingOut.add(session.id));
    try {
      await SessionService.revokeDevice(session);
      ToastService.show('Signed out from the device.');
      if (!mounted) return;
      setState(() {
        _sessions = _sessions?.where((s) => s.id != session.id).toList();
        _signingOut.remove(session.id);
      });
    } catch (e) {
      debugPrint('Revoke session failed: $e');
      ToastService.show(
        'Failed to sign out the device. Please try again.',
        type: ToastType.error,
      );
      if (mounted) setState(() => _signingOut.remove(session.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12, left: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'ACTIVE SESSIONS',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ),
              IconButton(
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                tooltip: 'Refresh',
                visualDensity: VisualDensity.compact,
                splashRadius: 16,
                mouseCursor: SystemMouseCursors.click,
              ),
            ],
          ),
        ),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: colorScheme.outline.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: colorScheme.outline, width: 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: _buildBody(theme),
        ),
      ],
    );
  }

  Widget _buildBody(ThemeData theme) {
    final colorScheme = theme.colorScheme;

    if (_loading && _sessions == null) {
      return const Padding(
        padding: EdgeInsets.all(28),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    final sessions = _sessions;
    if (_failed || sessions == null) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, color: colorScheme.error),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Could not load your sessions.',
                style: theme.textTheme.bodyMedium,
              ),
            ),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }

    if (sessions.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Text('No active sessions.', style: theme.textTheme.bodyMedium),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < sessions.length; i++) ...[
          if (i > 0)
            Divider(
              height: 1,
              thickness: 1,
              indent: 16,
              endIndent: 16,
              color: colorScheme.outline,
            ),
          _SessionTile(
            session: sessions[i],
            busy: _signingOut.contains(sessions[i].id),
            onSignOut: () => _confirmSignOut(sessions[i]),
          ),
        ],
      ],
    );
  }
}

class _SessionTile extends StatelessWidget {
  final UserSession session;
  final bool busy;
  final VoidCallback onSignOut;

  const _SessionTile({
    required this.session,
    required this.busy,
    required this.onSignOut,
  });

  static IconData _iconFor(SessionDeviceType type) {
    switch (type) {
      case SessionDeviceType.mobile:
        return Icons.smartphone_rounded;
      case SessionDeviceType.tablet:
        return Icons.tablet_mac_rounded;
      case SessionDeviceType.laptop:
        return Icons.laptop_mac_rounded;
      case SessionDeviceType.desktop:
        return Icons.desktop_windows_outlined;
      case SessionDeviceType.web:
        return Icons.language_rounded;
      case SessionDeviceType.unknown:
        return Icons.devices_other_rounded;
    }
  }

  static String _labelFor(SessionDeviceType type) {
    switch (type) {
      case SessionDeviceType.mobile:
        return 'Mobile';
      case SessionDeviceType.tablet:
        return 'Tablet';
      case SessionDeviceType.laptop:
        return 'Laptop';
      case SessionDeviceType.desktop:
        return 'Computer';
      case SessionDeviceType.web:
        return 'Web';
      case SessionDeviceType.unknown:
        return 'Device';
    }
  }

  String _lastActive() {
    if (session.isCurrent) return 'Using now';
    final diff = DateTime.now().difference(session.lastActiveAt);
    final exact = DateFormat('d MMM y, h:mm a').format(session.lastActiveAt);
    if (diff.inMinutes < 1) return 'Last used just now · $exact';
    if (diff.inHours < 1) {
      return 'Last used ${diff.inMinutes} min ago · $exact';
    }
    if (diff.inDays < 1) {
      return 'Last used ${diff.inHours} hr ago · $exact';
    }
    return 'Last used $exact';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final muted = colorScheme.onSurface.withValues(alpha: 0.6);

    final place = [
      if (session.ip != null) session.ip!,
      if (session.location != null) session.location!,
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: session.isCurrent
                  ? colorScheme.tertiary.withValues(alpha: 0.15)
                  : colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: Icon(
              _iconFor(session.deviceType),
              size: 20,
              color: session.isCurrent
                  ? colorScheme.tertiary
                  : colorScheme.onSurface,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      session.deviceName,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (session.isCurrent)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.tertiary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          'Current device',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.tertiary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    _labelFor(session.deviceType),
                    if (place.isNotEmpty) place,
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
                const SizedBox(height: 2),
                Text(
                  _lastActive(),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: session.isCurrent ? colorScheme.tertiary : muted,
                  ),
                ),
              ],
            ),
          ),
          if (!session.isCurrent) ...[
            const SizedBox(width: 12),
            busy
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        colorScheme.error,
                      ),
                    ),
                  )
                : TextButton.icon(
                    onPressed: onSignOut,
                    icon: Icon(
                      Icons.logout_rounded,
                      size: 16,
                      color: colorScheme.error,
                    ),
                    label: Text(
                      'Sign out',
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
          ],
        ],
      ),
    );
  }
}
