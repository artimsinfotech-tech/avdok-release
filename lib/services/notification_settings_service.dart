import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// Persists notification-related preferences and exposes platform deep-links
/// to the OS notification settings page (macOS / Windows).
///
/// Web is handled separately: browsers do not expose an OS-level settings
/// page, so callers should surface guidance instead of expecting a launch.
/// Outcome of asking the OS for notification permission.
enum NotificationPermissionResult {
  /// The user allowed notifications.
  granted,

  /// Declined, but the OS may still prompt again later.
  denied,

  /// The OS will not show a prompt anymore — only Settings can change this.
  blocked,
}

class NotificationSettingsService {
  NotificationSettingsService._();

  // ── Preference keys ──────────────────────────────────────────────────────
  static const String _kAppNotifications = 'notif_app_enabled';
  static const String _kInAppNotifications = 'notif_in_app_enabled';
  static const String _kInAppDuration = 'notif_in_app_duration_seconds';
  static const String _kSound = 'notif_sound';
  static const String _kHearingEnabled = 'notif_hearing_enabled';
  static const String _kHearingDays = 'notif_hearing_days';
  static const String _kAppointmentEnabled = 'notif_appointment_enabled';
  static const String _kAppointmentDays = 'notif_appointment_days';
  static const String _kPreviousInAppEnabled = 'notif_previous_in_app_enabled';
  static const String _kPreviousHearingEnabled =
      'notif_previous_hearing_enabled';
  static const String _kPreviousAppointmentEnabled =
      'notif_previous_appointment_enabled';

  static const MethodChannel _desktopNotificationChannel = MethodChannel(
    'com.avdok.artimsinfotech/notifications',
  );

  // ── Defaults ─────────────────────────────────────────────────────────────
  static const bool defaultAppNotifications = true;
  static const bool defaultInAppNotifications = true;
  static const int defaultInAppDurationSeconds = 3;
  static const int minInAppDurationSeconds = 2;
  static const int maxInAppDurationSeconds = 10;
  static const String defaultSound = 'default';
  static const bool defaultHearingEnabled = true;
  static const int defaultHearingDays = 2;
  static const bool defaultAppointmentEnabled = true;
  static const int defaultAppointmentDays = 1;

  /// Available notification sounds. `none` mutes, `default` uses the device
  /// sound, the rest are bundled extra sounds.
  static const List<NotificationSoundOption> soundOptions = [
    NotificationSoundOption(id: 'none', label: 'None'),
    NotificationSoundOption(id: 'default', label: 'Default (device default)'),
    NotificationSoundOption(id: 'chime', label: 'Chime'),
    NotificationSoundOption(id: 'bell', label: 'Bell'),
    NotificationSoundOption(id: 'ding', label: 'Ding'),
    NotificationSoundOption(id: 'pop', label: 'Pop'),
    NotificationSoundOption(id: 'sparkle', label: 'Sparkle'),
    NotificationSoundOption(id: 'marimba', label: 'Marimba'),
    NotificationSoundOption(id: 'pulse', label: 'Pulse'),
    NotificationSoundOption(id: 'breeze', label: 'Breeze'),
    NotificationSoundOption(id: 'success', label: 'Success'),
    NotificationSoundOption(id: 'alert', label: 'Alert'),
    NotificationSoundOption(id: 'echo', label: 'Echo'),
    NotificationSoundOption(id: 'soft', label: 'Soft'),
  ];

  // ── Readers ──────────────────────────────────────────────────────────────
  static Future<bool> getAppNotificationsEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_kAppNotifications) ??
      defaultAppNotifications;

  static Future<bool> getInAppNotificationsEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_kInAppNotifications) ??
      defaultInAppNotifications;

  /// How long an in-app notification card stays on screen (web / desktop).
  static Future<int> getInAppDurationSeconds() async {
    final stored = (await SharedPreferences.getInstance()).getInt(
      _kInAppDuration,
    );
    return (stored ?? defaultInAppDurationSeconds).clamp(
      minInAppDurationSeconds,
      maxInAppDurationSeconds,
    );
  }

  static Future<String> getSound() async =>
      (await SharedPreferences.getInstance()).getString(_kSound) ??
      defaultSound;

  static Future<bool> getHearingNotificationsEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_kHearingEnabled) ??
      defaultHearingEnabled;

  static Future<int> getHearingDays() async =>
      (await SharedPreferences.getInstance()).getInt(_kHearingDays) ??
      defaultHearingDays;

  // ── Writers ──────────────────────────────────────────────────────────────
  static Future<void> setAppNotificationsEnabled(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(
        _kAppNotifications,
        value,
      );

  static Future<void> setInAppNotificationsEnabled(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(
        _kInAppNotifications,
        value,
      );

  static Future<void> setInAppDurationSeconds(int value) async {
    final clamped = value.clamp(
      minInAppDurationSeconds,
      maxInAppDurationSeconds,
    );
    await (await SharedPreferences.getInstance()).setInt(
      _kInAppDuration,
      clamped,
    );
  }

  static Future<void> setSound(String value) async =>
      (await SharedPreferences.getInstance()).setString(_kSound, value);

  static Future<void> setHearingNotificationsEnabled(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(_kHearingEnabled, value);

  static Future<void> setHearingDays(int value) async {
    final clamped = value.clamp(1, 5);
    await (await SharedPreferences.getInstance()).setInt(
      _kHearingDays,
      clamped,
    );
  }

  // ── Appointment reminder ────────────────────────────────────────────────

  static Future<bool> getAppointmentNotificationsEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_kAppointmentEnabled) ??
      defaultAppointmentEnabled;

  static Future<int> getAppointmentDays() async =>
      (await SharedPreferences.getInstance()).getInt(_kAppointmentDays) ??
      defaultAppointmentDays;

  static Future<void> setAppointmentNotificationsEnabled(bool value) async =>
      (await SharedPreferences.getInstance()).setBool(
        _kAppointmentEnabled,
        value,
      );

  static Future<void> setAppointmentDays(int value) async {
    final clamped = value.clamp(1, 5);
    await (await SharedPreferences.getInstance()).setInt(
      _kAppointmentDays,
      clamped,
    );
  }

  /// Saves the current dependent-toggle values before switching them off.
  static Future<void> suspendDependentNotifications({
    required bool inAppEnabled,
    bool hearingEnabled = false,
    bool appointmentEnabled = false,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    await Future.wait([
      preferences.setBool(_kPreviousInAppEnabled, inAppEnabled),
      preferences.setBool(_kPreviousHearingEnabled, hearingEnabled),
      preferences.setBool(_kPreviousAppointmentEnabled, appointmentEnabled),
      preferences.setBool(_kInAppNotifications, false),
      preferences.setBool(_kHearingEnabled, false),
      preferences.setBool(_kAppointmentEnabled, false),
    ]);
  }

  /// Restores the values that were active before the master switch was off.
  static Future<NotificationToggleSnapshot>
  restoreDependentNotifications() async {
    final preferences = await SharedPreferences.getInstance();
    final snapshot = NotificationToggleSnapshot(
      inAppEnabled:
          preferences.getBool(_kPreviousInAppEnabled) ??
          defaultInAppNotifications,
      hearingEnabled:
          preferences.getBool(_kPreviousHearingEnabled) ??
          defaultHearingEnabled,
      appointmentEnabled:
          preferences.getBool(_kPreviousAppointmentEnabled) ??
          defaultAppointmentEnabled,
    );
    await Future.wait([
      preferences.setBool(_kInAppNotifications, snapshot.inAppEnabled),
      preferences.setBool(_kHearingEnabled, snapshot.hearingEnabled),
      preferences.setBool(_kAppointmentEnabled, snapshot.appointmentEnabled),
    ]);
    return snapshot;
  }

  // ── Platform capabilities ────────────────────────────────────────────────

  /// Web, macOS and Windows show live notifications as animated in-app cards
  /// (dropping out of the header bell) instead of an OS / browser notification
  /// while the window is in front. Android and iOS keep the system banner.
  static bool get usesInAppNotificationUi =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows;

  /// Platforms that gate notifications behind a runtime permission prompt
  /// (Android 13+ POST_NOTIFICATIONS, iOS user authorization).
  static bool get usesRuntimePermission =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Whether the platform uses device notification sounds (configured in OS settings)
  /// instead of in-app sound selection. Android follows the device settings model.
  static bool get usesDeviceNotificationSound =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Whether a custom in-app notification tone can be selected and played.
  /// iOS, macOS, and Windows allow custom sound selection within the app.
  static bool get supportsCustomNotificationSound =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  // ── Platform settings deep-link ──────────────────────────────────────────

  /// Whether the current platform supports opening an OS notification
  /// settings page directly.
  ///
  /// Android / iOS are deliberately excluded: there we show the native
  /// permission prompt instead of sending the user out to Settings.
  static bool get canOpenPlatformSettings =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  /// Asks the OS for notification permission on Android / iOS using the very
  /// same flow as first launch (see `NotificationService.initialize`):
  /// Firebase Messaging on iOS, `POST_NOTIFICATIONS` on Android.
  ///
  /// Both platforms only ever display the system dialog while the permission is
  /// still undecided. Once the user has denied it, `request()` returns straight
  /// away without showing anything — that case is reported as
  /// [NotificationPermissionResult.blocked] so the caller can offer Settings,
  /// which is the only remaining way to turn notifications back on.
  static Future<NotificationPermissionResult>
  requestSystemNotificationPermission() async {
    if (!usesRuntimePermission) return NotificationPermissionResult.blocked;

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        // notDetermined is the only state where iOS still shows the dialog.
        final current = await FirebaseMessaging.instance
            .getNotificationSettings();
        if (current.authorizationStatus == AuthorizationStatus.denied) {
          return NotificationPermissionResult.blocked;
        }

        final settings = await FirebaseMessaging.instance.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
        switch (settings.authorizationStatus) {
          case AuthorizationStatus.authorized:
          case AuthorizationStatus.provisional:
            return NotificationPermissionResult.granted;
          case AuthorizationStatus.denied:
            return NotificationPermissionResult.blocked;
          case AuthorizationStatus.notDetermined:
            return NotificationPermissionResult.denied;
        }
      } catch (error) {
        debugPrint('iOS notification permission request failed: $error');
        return NotificationPermissionResult.denied;
      }
    }

    try {
      // Android: permanentlyDenied means the OS will no longer prompt.
      if (await Permission.notification.isPermanentlyDenied) {
        return NotificationPermissionResult.blocked;
      }
      final status = await Permission.notification.request();
      if (status.isGranted || status.isLimited || status.isProvisional) {
        return NotificationPermissionResult.granted;
      }
      return status.isPermanentlyDenied
          ? NotificationPermissionResult.blocked
          : NotificationPermissionResult.denied;
    } catch (error) {
      debugPrint('Notification permission request failed: $error');
      return NotificationPermissionResult.denied;
    }
  }

  /// Opens the OS settings page for this app's notifications.
  /// On iOS/Android: opens Settings > Notifications > Avdok (where sound is configured).
  /// On macOS/Windows: opens system notification preferences.
  static Future<bool> openAppNotificationSettings() async {
    try {
      return await openAppSettings();
    } catch (error) {
      debugPrint('Failed to open app settings: $error');
      return false;
    }
  }

  /// Returns whether the operating system currently allows Avdok notifications.
  ///
  /// `null` means the status could not be determined — the platform has no
  /// native implementation, or the running binary predates it. Callers should
  /// treat that as "unknown" rather than "denied".
  static Future<bool?> areSystemNotificationsEnabled() async {
    if (kIsWeb) return null;

    if (usesRuntimePermission) {
      try {
        final status = await Permission.notification.status;
        return status.isGranted || status.isLimited || status.isProvisional;
      } catch (error) {
        debugPrint('Failed to read notification permission: $error');
        return null;
      }
    }

    if (defaultTargetPlatform != TargetPlatform.macOS &&
        defaultTargetPlatform != TargetPlatform.windows) {
      return null;
    }

    try {
      return await _desktopNotificationChannel.invokeMethod<bool>(
        'areNotificationsEnabled',
      );
    } on MissingPluginException {
      return null;
    } catch (error) {
      debugPrint('Failed to read system notification status: $error');
      return null;
    }
  }

  /// Opens Avdok's OS notification settings when the platform supports it.
  /// On macOS, opens the Notifications pane in System Settings.
  /// On Windows, attempts to open Avdok's specific notification page.
  static Future<bool> openPlatformNotificationSettings() async {
    if (kIsWeb) return false;

    // Android / iOS never deep-link here: the permission prompt is the flow.
    if (usesRuntimePermission) return false;

    if (defaultTargetPlatform == TargetPlatform.macOS) {
      try {
        final result = await _desktopNotificationChannel.invokeMethod<bool>(
          'openNotificationSettings',
        );
        return result ?? false;
      } catch (e) {
        debugPrint('Failed to open macOS notification settings: $e');
        return false;
      }
    } else if (defaultTargetPlatform == TargetPlatform.windows) {
      final candidates = [
        Uri.parse('ms-settings:notifications?appid=ArtimsInfotech.Avdok'),
        Uri.parse('ms-settings:notifications'),
      ];

      for (final uri in candidates) {
        try {
          if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
            return true;
          }
        } catch (_) {
          // Try the general notification settings page next.
        }
      }
    }
    return false;
  }
}

class NotificationToggleSnapshot {
  final bool inAppEnabled;
  final bool hearingEnabled;
  final bool appointmentEnabled;

  const NotificationToggleSnapshot({
    required this.inAppEnabled,
    required this.hearingEnabled,
    required this.appointmentEnabled,
  });
}

/// A selectable notification sound.
class NotificationSoundOption {
  final String id;
  final String label;
  const NotificationSoundOption({required this.id, required this.label});
}
