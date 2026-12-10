import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../services/notification_settings_service.dart';
import '../../../services/notification_sound_service.dart';

/// A self-contained "Notifications" settings section.
///
/// Contains:
///  • app-notification master toggle + link to OS settings (macOS/Windows)
///  • in-app notification delivery toggle (+ card duration on web / desktop)
///  • notification sound selector
class NotificationSection extends StatefulWidget {
  final bool compact;

  const NotificationSection({super.key, this.compact = false});

  @override
  State<NotificationSection> createState() => _NotificationSectionState();
}

class _NotificationSectionState extends State<NotificationSection>
    with WidgetsBindingObserver {
  bool _loading = true;
  bool _updatingMaster = false;
  bool _waitingForSystemAuthorization = false;
  Timer? _authorizationPollTimer;
  int _authorizationPollAttempts = 0;

  bool _appEnabled = NotificationSettingsService.defaultAppNotifications;
  bool _inAppEnabled = NotificationSettingsService.defaultInAppNotifications;
  String _sound = NotificationSettingsService.defaultSound;
  int _inAppDurationSeconds =
      NotificationSettingsService.defaultInAppDurationSeconds;

  /// Web, macOS and Windows show live notifications as in-app cards, so the
  /// card duration can be chosen there. Android / iOS never show it.
  bool get _showsInAppDuration =>
      NotificationSettingsService.usesInAppNotificationUi;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    final app = await NotificationSettingsService.getAppNotificationsEnabled();
    final inApp =
        await NotificationSettingsService.getInAppNotificationsEnabled();
    final sound = await NotificationSettingsService.getSound();
    final duration =
        await NotificationSettingsService.getInAppDurationSeconds();
    if (!mounted) return;
    setState(() {
      _appEnabled = app;
      _inAppEnabled = app && inApp;
      _sound = sound;
      _inAppDurationSeconds = duration;
      _loading = false;
    });
  }

  Future<void> _setAppEnabled(bool value) async {
    if (_updatingMaster) return;

    if (!value) {
      final inAppEnabled = _inAppEnabled;
      setState(() {
        _updatingMaster = true;
        _waitingForSystemAuthorization = false;
        _appEnabled = false;
        _inAppEnabled = false;
      });
      await Future.wait([
        NotificationSettingsService.setAppNotificationsEnabled(false),
        NotificationSettingsService.suspendDependentNotifications(
          inAppEnabled: inAppEnabled,
        ),
        NotificationSoundService.stop(),
      ]);
      _stopAuthorizationPolling();
      if (mounted) setState(() => _updatingMaster = false);
      return;
    }

    setState(() => _updatingMaster = true);
    final systemEnabled =
        await NotificationSettingsService.areSystemNotificationsEnabled();

    // Already authorised: restore silently, never open System Settings.
    if (systemEnabled == true) {
      await _enableAndRestoreDependents();
      return;
    }

    // Android / iOS: show the native permission prompt. Only fall back to the
    // settings page when the OS refuses to prompt again (already denied).
    if (NotificationSettingsService.usesRuntimePermission) {
      final result =
          await NotificationSettingsService.requestSystemNotificationPermission();
      if (result == NotificationPermissionResult.granted) {
        await _enableAndRestoreDependents();
        return;
      }
      await NotificationSettingsService.setAppNotificationsEnabled(false);
      if (!mounted) return;
      setState(() {
        _appEnabled = false;
        _updatingMaster = false;
      });
      if (result == NotificationPermissionResult.blocked) {
        await NotificationSettingsService.openAppNotificationSettings();
      }
      return;
    }

    // Status unknown (web, or no native implementation in this build): honour
    // the user's intent and let them confirm on the platform settings page.
    if (systemEnabled == null) {
      await _enableAndRestoreDependents();
      if (mounted) await _openPlatformNotificationSettings();
      return;
    }

    await NotificationSettingsService.setAppNotificationsEnabled(false);
    if (!mounted) return;
    setState(() {
      _appEnabled = false;
      _updatingMaster = false;
      _waitingForSystemAuthorization = true;
    });
    _startAuthorizationPolling();
    await _openPlatformNotificationSettings();
  }

  Future<void> _enableAndRestoreDependents() async {
    final snapshot =
        await NotificationSettingsService.restoreDependentNotifications();
    await NotificationSettingsService.setAppNotificationsEnabled(true);
    if (!mounted) return;
    setState(() {
      _appEnabled = true;
      _inAppEnabled = snapshot.inAppEnabled;
      _updatingMaster = false;
      _waitingForSystemAuthorization = false;
    });
    _stopAuthorizationPolling();
  }

  void _startAuthorizationPolling() {
    _authorizationPollAttempts = 0;
    _authorizationPollTimer?.cancel();
    _authorizationPollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _recheckSystemAuthorization(),
    );
  }

  void _stopAuthorizationPolling() {
    _authorizationPollTimer?.cancel();
    _authorizationPollTimer = null;
  }

  Future<void> _recheckSystemAuthorization() async {
    if (!_waitingForSystemAuthorization || _updatingMaster) return;

    // Give up after ~2 minutes so the check never polls the OS forever.
    if (_authorizationPollTimer != null && ++_authorizationPollAttempts > 60) {
      _stopAuthorizationPolling();
      if (mounted) {
        setState(() => _waitingForSystemAuthorization = false);
      }
      return;
    }

    setState(() => _updatingMaster = true);
    final enabled =
        await NotificationSettingsService.areSystemNotificationsEnabled();
    if (enabled == true) {
      await _enableAndRestoreDependents();
      return;
    }

    // Unknown status means there is nothing to wait for — stop rechecking
    // instead of retrying a call this build cannot answer.
    if (enabled == null) {
      _stopAuthorizationPolling();
      if (mounted) {
        setState(() {
          _waitingForSystemAuthorization = false;
          _updatingMaster = false;
        });
      }
      return;
    }

    if (mounted) setState(() => _updatingMaster = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _recheckSystemAuthorization();
    }
  }

  Future<void> _openPlatformNotificationSettings() async {
    final scheme = Theme.of(context).colorScheme;
    if (!NotificationSettingsService.canOpenPlatformSettings) {
      // Web: no OS page — show guidance instead.
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          backgroundColor: scheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: scheme.primary.withValues(alpha: 0.15)),
          ),
          title: const Text('Browser notifications'),
          content: const Text(
            'To enable browser notifications, click the lock icon in your browser address bar, or go to your browser Settings → Privacy & security → Site settings → Notifications.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    await NotificationSettingsService.openPlatformNotificationSettings();
  }

  void _setInAppEnabled(bool value) {
    setState(() => _inAppEnabled = value);
    NotificationSettingsService.setInAppNotificationsEnabled(value);
  }

  void _setInAppDuration(int seconds) {
    setState(() => _inAppDurationSeconds = seconds);
    NotificationSettingsService.setInAppDurationSeconds(seconds);
  }

  Future<void> _setSound(String value) async {
    setState(() => _sound = value);
    await NotificationSettingsService.setSound(value);
    await NotificationSoundService.play(value);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopAuthorizationPolling();
    NotificationSoundService.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── 1. Master app-notification toggle ──────────────────────────────
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.primary.withValues(alpha: 0.1)),
          ),
          child: _NotifSwitchTile(
            value: _appEnabled,
            onChanged: _updatingMaster
                ? null
                : (value) {
                    _setAppEnabled(value);
                  },
            label: 'App notifications',
            sub: 'Click to open notification settings for your device',
            icon: Icons.notifications_rounded,
            accent: const Color(0xFFF59E0B),
            compact: widget.compact,
          ),
        ),

        IgnorePointer(
          ignoring: !_appEnabled,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: _appEnabled ? 1 : 0.45,
            child: Column(
              children: [
                // ── 2. In-app delivery toggle ──────────────────────────────
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: scheme.primary.withValues(alpha: 0.1),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _NotifSwitchTile(
                          value: _inAppEnabled,
                          onChanged: _setInAppEnabled,
                          label: 'Show while app is open',
                          sub: _showsInAppDuration
                              ? 'Show live notification cards from the bell instead of system alerts'
                              : 'Display in-app banner notifications',
                          icon: Icons.open_in_new_rounded,
                          accent: const Color(0xFFEF4444),
                          compact: widget.compact,
                        ),
                        if (_showsInAppDuration)
                          AnimatedSize(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.topCenter,
                            child: _inAppEnabled
                                ? _InAppDurationSelector(
                                    seconds: _inAppDurationSeconds,
                                    onChanged: _setInAppDuration,
                                    compact: widget.compact,
                                  )
                                : const SizedBox(width: double.infinity),
                          ),
                      ],
                    ),
                  ),
                ),

                // ── 3. Sound selection ─────────────────────────────────────
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: _SoundTile(
                    sound: _sound,
                    onChanged: _setSound,
                    compact: widget.compact,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────

/// Segmented 2–10 second picker for how long a live notification card stays.
class _InAppDurationSelector extends StatelessWidget {
  final int seconds;
  final ValueChanged<int> onChanged;
  final bool compact;

  const _InAppDurationSelector({
    required this.seconds,
    required this.onChanged,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const min = NotificationSettingsService.minInAppDurationSeconds;
    const max = NotificationSettingsService.maxInAppDurationSeconds;

    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(height: 1, color: scheme.primary.withValues(alpha: 0.08)),
          const SizedBox(height: 14),
          Row(
            children: [
              Icon(
                Icons.timer_outlined,
                size: 16,
                color: scheme.onSurface.withValues(alpha: 0.6),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Display duration',
                  style: GoogleFonts.poppins(
                    fontSize: compact ? 11 : 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '$seconds seconds',
                style: GoogleFonts.poppins(
                  fontSize: compact ? 10 : 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: scheme.outline.withValues(alpha: 0.18)),
            ),
            child: Row(
              children: [
                for (var value = min; value <= max; value++)
                  Expanded(
                    child: _DurationSegment(
                      label: '${value}s',
                      selected: value == seconds,
                      onTap: () => onChanged(value),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DurationSegment extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _DurationSegment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? scheme.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: GoogleFonts.poppins(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected
                  ? scheme.onPrimary
                  : scheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────

class _SoundTile extends StatelessWidget {
  final String sound;
  final ValueChanged<String> onChanged;
  final bool compact;

  const _SoundTile({
    required this.sound,
    required this.onChanged,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const _IconBadge(
                icon: Icons.volume_up_rounded,
                accent: Color(0xFF8B5CF6),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Notification sound',
                      style: GoogleFonts.poppins(
                        fontSize: compact ? 12 : 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Select a sound to preview it',
                      style: GoogleFonts.poppins(
                        fontSize: compact ? 10 : 11,
                        color: scheme.onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final cardWidth = constraints.maxWidth < 480
                  ? (constraints.maxWidth - 8) / 2
                  : (constraints.maxWidth - 16) / 3;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in NotificationSettingsService.soundOptions)
                    SizedBox(
                      width: cardWidth,
                      child: _SoundCard(
                        option: option,
                        selected: sound == option.id,
                        onTap: () => onChanged(option.id),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SoundCard extends StatelessWidget {
  final NotificationSoundOption option;
  final bool selected;
  final VoidCallback onTap;

  const _SoundCard({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icon = switch (option.id) {
      'none' => Icons.volume_off_rounded,
      'default' => Icons.notifications_active_rounded,
      'chime' => Icons.music_note_rounded,
      'bell' => Icons.notifications_rounded,
      'ding' => Icons.audio_file_rounded,
      'sparkle' => Icons.auto_awesome_rounded,
      'marimba' => Icons.piano_rounded,
      'pulse' => Icons.monitor_heart_rounded,
      'breeze' => Icons.air_rounded,
      'success' => Icons.check_circle_outline_rounded,
      'alert' => Icons.warning_amber_rounded,
      'echo' => Icons.surround_sound_rounded,
      'soft' => Icons.spa_rounded,
      _ => Icons.graphic_eq_rounded,
    };

    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.1)
          : scheme.onSurface.withValues(alpha: 0.035),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? scheme.primary
                  : scheme.outline.withValues(alpha: 0.18),
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: selected
                    ? scheme.primary
                    : scheme.onSurface.withValues(alpha: 0.55),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  option.label.replaceFirst(' (device default)', ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? scheme.primary : scheme.onSurface,
                  ),
                ),
              ),
              if (selected)
                Icon(
                  Icons.check_circle_rounded,
                  size: 16,
                  color: scheme.primary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────

/// A label + subtitle + switch row with a coloured icon badge.
class _NotifSwitchTile extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;
  final String sub;
  final IconData icon;
  final Color accent;
  final bool compact;

  const _NotifSwitchTile({
    required this.value,
    required this.onChanged,
    required this.label,
    required this.sub,
    required this.icon,
    required this.accent,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    final tertiary = Theme.of(context).colorScheme.tertiary;
    return Row(
      children: [
        _IconBadge(icon: icon, accent: accent),
        SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: GoogleFonts.poppins(
                  fontSize: compact ? 12 : 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                sub,
                style: GoogleFonts.poppins(
                  fontSize: compact ? 10 : 11,
                  color: Colors.grey.shade500,
                ),
              ),
            ],
          ),
        ),
        SizedBox(width: 12),
        Switch.adaptive(
          value: value,
          onChanged: onChanged,
          activeTrackColor: tertiary,
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────

class _IconBadge extends StatelessWidget {
  final IconData icon;
  final Color accent;

  const _IconBadge({required this.icon, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(7),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 16, color: accent),
    );
  }
}
