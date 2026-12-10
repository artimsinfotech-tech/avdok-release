import 'dart:developer';
import 'package:avdok/services/e2ee/e2ee_session.dart';
import 'package:firebase_core/firebase_core.dart';
import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/notification_settings_service.dart';
import 'package:avdok/services/notification_sound_service.dart';
import 'package:avdok/services/in_app_notification/in_app_notification_controller.dart';
import 'package:avdok/Global/functions/notification_routing.dart';
import 'package:rxdart/rxdart.dart';
import 'dart:convert';
import 'web_notification_helper_stub.dart'
    if (dart.library.js_interop) 'web_notification_helper.dart'
    as web_notification;

// ── WASM/Web Note ────────────────────────────────────────────────────────────
// This file intentionally avoids `dart:io` (which is unavailable in Web/WASM).
// All platform checks use `kIsWeb` and `defaultTargetPlatform` from
// `package:flutter/foundation.dart`.
// ─────────────────────────────────────────────────────────────────────────────

/// Firebase Web Push VAPID Key.
/// Get from: Firebase Console → Project Settings → Cloud Messaging → Web Push certificates
const String _vapidKey =
    'BPiRrcLUdFFGyeiXNxde5slVS1E3H8TjrjKppZlAmaF3ceMWKGG-_bAMxZ92Xopi4-v8zKH0fYIdyF0bE1gUwDk';

/// Top-level function — must be at the top level and registered before runApp().
/// Only used on native (Android/iOS). Background FCM on Web is handled by
/// the Service Worker (firebase-messaging-sw.js).
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  // Ensure Firebase is initialized if not already
  try {
    await Firebase.initializeApp();
  } catch (_) {
    // Already initialized or platform doesn't support it
  }
  log("Handling a background message: ${message.messageId}");
  if (message.notification != null) {
    log(
      "Message also contained a notification: ${message.notification?.title}",
    );
  }
}

class NotificationService {
  static final FirebaseMessaging _fcm = FirebaseMessaging.instance;
  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static StreamSubscription? _notificationsSubscription;
  static StreamSubscription? _authStateSubscription;

  /// Call this in main() before runApp(), right after Firebase.initializeApp().
  /// Only registers background handler on native platforms (not Web/WASM).
  static void registerBackgroundHandler() {
    if (!kIsWeb) {
      FirebaseMessaging.onBackgroundMessage(
        _firebaseMessagingBackgroundHandler,
      );
    }
  }

  /// Call this from within the home page's initState (via postFrameCallback).
  /// Works on Android, iOS, Web, and Web-WASM.
  static Future<void> initialize() async {
    log('NotificationService: Starting initialization...');
    debugPrint('NotificationService: Starting initialization (debugPrint)...');

    // Start realtime database stream for notifications
    initializeNotificationsStream();

    // ── Step 1: Request permission ──────────────────────────────────────────
    bool permissionGranted = false;

    if (kIsWeb) {
      log('NotificationService: Requesting Web permission...');
      // Web: use Firebase's built-in permission flow
      try {
        final settings = await _fcm.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
        permissionGranted =
            settings.authorizationStatus == AuthorizationStatus.authorized;
        log(
          'NotificationService: Web FCM permission status: ${settings.authorizationStatus}',
        );
      } catch (e) {
        log('NotificationService: Web FCM permission error: $e');
      }
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      // Android 13+ requires POST_NOTIFICATIONS at runtime via permission_handler
      final status = await Permission.notification.request();
      permissionGranted = status == PermissionStatus.granted;
      log('Android notification permission: $status');
    } else if (defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      // iOS/macOS: use Firebase's built-in permission flow.
      // This can throw rather than return a denied status — on macOS it raises
      // "Notifications are not allowed for this application" when the bundle
      // isn't registered with the system's notification database. Swallow it so
      // a permission failure doesn't abort the rest of initialization (local
      // notification setup, the onMessage listener, the DB-backed stream).
      try {
        final settings = await _fcm.requestPermission(
          alert: true,
          badge: true,
          sound: true,
        );
        permissionGranted =
            settings.authorizationStatus == AuthorizationStatus.authorized ||
            settings.authorizationStatus == AuthorizationStatus.provisional;
        log('Apple FCM permission status: ${settings.authorizationStatus}');
      } catch (e) {
        log('NotificationService: Apple FCM permission request failed: $e');
      }
    }

    // ── Step 2: Setup local notifications (Android/iOS only) ────────────────
    // flutter_local_notifications is NOT supported on Web/WASM.
    if (!kIsWeb) {
      // Create a high-importance channel for Android 8.0+ to ensure
      // heads-up alerts and sound work correctly.
      const AndroidNotificationChannel channel = AndroidNotificationChannel(
        'high_importance_channel',
        'High Importance Notifications',
        description: 'This channel is used for important notifications.',
        importance: Importance.max,
        playSound: true,
      );

      await _localNotifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(channel);

      const AndroidInitializationSettings initializationSettingsAndroid =
          AndroidInitializationSettings('@drawable/ic_notification');

      const DarwinInitializationSettings initializationSettingsDarwin =
          DarwinInitializationSettings();

      const WindowsInitializationSettings initializationSettingsWindows =
          WindowsInitializationSettings(
            appName: 'Avdok',
            appUserModelId: 'ArtimsInfotech.Avdok',
            guid: '63b1456e-d130-4f69-8c76-bbb917dc13d1',
          );

      const InitializationSettings initializationSettings =
          InitializationSettings(
            android: initializationSettingsAndroid,
            iOS: initializationSettingsDarwin,
            macOS: initializationSettingsDarwin,
            windows: initializationSettingsWindows,
          );

      await _localNotifications.initialize(
        settings: initializationSettings,
        onDidReceiveNotificationResponse: _onLocalNotificationTap,
      );
    }

    // ── Step 3: Listen for foreground messages ───────────────────────────────
    FirebaseMessaging.onMessage.listen(
      (RemoteMessage message) {
        log('NotificationService: Got a message whilst in the foreground!');
        log('NotificationService: Message data: ${message.data}');
        // An encryption approval request: the admin's open app shows it.
        E2eeSession.onPushInForeground(message.data);
        if (message.notification != null) {
          log(
            'NotificationService: Notification title="${message.notification?.title}" body="${message.notification?.body}"',
          );
          // On native, we display it ourselves via flutter_local_notifications.
          // On Web, we must manually trigger the browser Notification API.
          if (!kIsWeb) {
            _showLocalNotification(message);
          } else {
            _showWebNotification(message);
          }
        } else {
          log(
            'NotificationService: Message has no notification payload, skipping display',
          );
        }
      },
      onError: (error) {
        log('NotificationService: Error in onMessage listener: $error');
      },
    );

    // ── Step 4: Handle notification taps on iOS/Android ─────────────────────
    // These cover every app state:
    //  * Foreground tap on a local notification → onDidReceiveNotificationResponse
    //  * Background tap (app alive in background) → onMessageOpenedApp
    //  * Terminated (cold start) tap → getInitialMessage
    if (!kIsWeb) {
      // App opened from a notification while it was in the background.
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        log(
          'NotificationService: App opened from notification (background tap)',
        );
        log('NotificationService: Data: ${message.data}');
        _openNotificationRoute(message);
      });

      // App was completely terminated and launched from a notification tap.
      try {
        final initialMessage = await FirebaseMessaging.instance
            .getInitialMessage();
        if (initialMessage != null) {
          log(
            'NotificationService: App launched from notification (cold start)',
          );
          log('NotificationService: Data: ${initialMessage.data}');
          _openNotificationRoute(initialMessage);
        }
      } catch (e) {
        log('NotificationService: getInitialMessage error: $e');
      }
    }

    // ── Step 5: Sync FCM token if permission was granted ────────────────────
    if (permissionGranted) {
      log('NotificationService: Permission granted, syncing token...');
      await syncToken();

      // Listen for future token refreshes
      _fcm.onTokenRefresh.listen((String newToken) async {
        log('NotificationService: Token refreshed, updating...');
        await _updateTokenInSupabase(newToken);
      });
    } else {
      log('NotificationService: Permission denied. Skipping FCM token sync.');
    }
  }

  static Future<void> _showLocalNotification(RemoteMessage message) async {
    final appEnabled =
        await NotificationSettingsService.getAppNotificationsEnabled();
    final inAppEnabled =
        await NotificationSettingsService.getInAppNotificationsEnabled();

    log(
      '_showLocalNotification: appEnabled=$appEnabled, inAppEnabled=$inAppEnabled',
    );

    if (!appEnabled || !inAppEnabled) {
      log('_showLocalNotification: Skipping notification (settings disabled)');
      return;
    }

    // macOS / Windows: while the window is in front, the realtime stream shows
    // this as an animated in-app card instead (always false on Android / iOS).
    if (InAppNotificationController.instance.replacesSystemNotification()) {
      log('_showLocalNotification: Shown as in-app card instead');
      unawaited(
        InAppNotificationController.instance.presentFromPush(
          title: message.notification?.title ?? 'Notification',
          body: message.notification?.body ?? '',
          routePage:
              (message.data['route'] ?? message.data['route_page']) as String?,
        ),
      );
      return;
    }

    final sound = await NotificationSettingsService.getSound();
    // Custom tones are generated in-app, so they can only be matched to the OS
    // alert on platforms we support for that (iOS / macOS). Everywhere else the
    // OS default sound is used.
    final customSoundSupported =
        NotificationSettingsService.supportsCustomNotificationSound;
    final useSystemSound =
        sound == 'default' || (sound != 'none' && !customSoundSupported);

    final androidPlatformChannelSpecifics = AndroidNotificationDetails(
      'high_importance_channel',
      'High Importance Notifications',
      importance: Importance.max,
      priority: Priority.high,
      playSound: useSystemSound,
      icon: '@drawable/ic_notification',
    );

    final darwinPlatformChannelSpecifics = DarwinNotificationDetails(
      presentAlert: true,
      presentBanner: true,
      presentList: true,
      presentBadge: true,
      presentSound: useSystemSound,
    );

    final windowsPlatformChannelSpecifics = WindowsNotificationDetails(
      audio: useSystemSound
          ? WindowsNotificationAudio.preset(
              sound: WindowsNotificationSound.defaultSound,
            )
          : WindowsNotificationAudio.silent(),
    );

    final platformChannelSpecifics = NotificationDetails(
      android: androidPlatformChannelSpecifics,
      iOS: darwinPlatformChannelSpecifics,
      macOS: darwinPlatformChannelSpecifics,
      windows: windowsPlatformChannelSpecifics,
    );

    // Encode the route_page + message id into the notification payload so that
    // tapping the notification can open the right page.
    // The FCM data payload carries the route under `route` (set by the
    // send-notification edge function); fall back to `route_page` for messages
    // stored with the in-app key.
    final routePage =
        (message.data['route'] as String?) ??
        (message.data['route_page'] as String?) ??
        '';
    final payload = jsonEncode({
      'route_page': routePage,
      'message_id': message.messageId ?? '',
    });

    try {
      await _localNotifications.show(
        id: message.hashCode,
        title: message.notification?.title,
        body: message.notification?.body,
        notificationDetails: platformChannelSpecifics,
        payload: payload,
      );
      log(
        '_showLocalNotification: Successfully displayed notification "${message.notification?.title}"',
      );
    } catch (e) {
      log('_showLocalNotification: Error displaying notification: $e');
    }

    if (sound != 'none' && !useSystemSound) {
      try {
        await NotificationSoundService.play(sound);
      } catch (e) {
        log('_showLocalNotification: Error playing sound: $e');
      }
    }
  }

  /// Shows a browser notification on web when the app is in the foreground.
  /// Uses the browser's Notification API (via the conditional web helper).
  static Future<void> _showWebNotification(RemoteMessage message) async {
    if (!kIsWeb) return;

    final appEnabled =
        await NotificationSettingsService.getAppNotificationsEnabled();
    final inAppEnabled =
        await NotificationSettingsService.getInAppNotificationsEnabled();

    log(
      '_showWebNotification: appEnabled=$appEnabled, inAppEnabled=$inAppEnabled',
    );

    if (!appEnabled || !inAppEnabled) {
      log('_showWebNotification: Skipping notification (settings disabled)');
      return;
    }

    // While the tab is in front, the realtime stream shows this as an animated
    // in-app card instead of a browser notification.
    if (InAppNotificationController.instance.replacesSystemNotification()) {
      log('_showWebNotification: Shown as in-app card instead');
      unawaited(
        InAppNotificationController.instance.presentFromPush(
          title: message.notification?.title ?? 'Notification',
          body: message.notification?.body ?? '',
          routePage:
              (message.data['route'] ?? message.data['route_page']) as String?,
        ),
      );
      return;
    }

    try {
      final title = message.notification?.title ?? 'Notification';
      final body = message.notification?.body ?? '';

      final route =
          (message.data['route'] ?? message.data['route_page']) as String?;
      await web_notification.showWebNotification(
        title: title,
        body: body,
        // A login approval request opens the approve dialog.
        onClick: route?.trim() == NotificationRouter.approvalsRoute
            ? NotificationRouter.openApprovalsNow
            : null,
      );

      log(
        '_showWebNotification: Successfully displayed web notification "$title"',
      );
    } catch (e) {
      log('_showWebNotification: Error displaying web notification: $e');
    }
  }

  /// Called when the user taps a notification that flutter_local_notifications
  /// displayed (foreground on Android/iOS). The route_page + message id were
  /// encoded into the notification payload when it was shown.
  static Future<void> _onLocalNotificationTap(
    NotificationResponse response,
  ) async {
    log(
      'NotificationService: Local notification tapped, payload: ${response.payload}',
    );
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;

    try {
      final decoded = jsonDecode(payload) as Map<String, dynamic>;
      await NotificationRouter.open(
        decoded['route_page'] as String?,
        messageId: decoded['message_id'] as String?,
      );
    } catch (e) {
      log('NotificationService: Error handling local notification tap: $e');
    }
  }

  /// Routes the user to the page referenced by an FCM message's route data key
  /// (background tap / cold-start launch).
  static Future<void> _openNotificationRoute(RemoteMessage message) async {
    log(
      'NotificationService: Opening route for message '
      '${message.messageId}: ${message.data}',
    );
    // The send-notification edge function puts the route under `route`.
    final routePage =
        (message.data['route'] as String?) ??
        (message.data['route_page'] as String?);
    await NotificationRouter.open(routePage, messageId: message.messageId);
  }

  /// Gets the FCM token and upserts it into the Supabase profiles table.
  static Future<void> syncToken() async {
    try {
      // Apple platforms: FCM cannot mint a token until APNs has handed one over.
      // On a cold start that can lag a moment, so poll briefly before giving up.
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS)) {
        String? apnsToken = await _fcm.getAPNSToken();
        for (var attempt = 0; attempt < 5 && apnsToken == null; attempt++) {
          await Future.delayed(const Duration(seconds: 1));
          apnsToken = await _fcm.getAPNSToken();
        }
        if (apnsToken == null) {
          log(
            'APNS token unavailable. Check that the Push Notifications '
            'capability is enabled and GoogleService-Info.plist is bundled. '
            'Skipping FCM token sync.',
          );
          return;
        }
        log('APNS token acquired.');
      }

      // Web requires a VAPID key; native platforms do not.
      final token = kIsWeb
          ? await _fcm.getToken(vapidKey: _vapidKey)
          : await _fcm.getToken();

      if (token != null) {
        log("FCM Token: $token");
        await _updateTokenInSupabase(token);
      } else {
        log("FCM token is null — permission may have been denied.");
      }
    } catch (e) {
      log("Error getting FCM token: $e");
    }
  }

  static Future<void> _updateTokenInSupabase(String token) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;

    try {
      // Determine platform without using dart:io
      final String platform;
      if (kIsWeb) {
        platform = 'web';
      } else if (defaultTargetPlatform == TargetPlatform.android) {
        platform = 'android';
      } else if (defaultTargetPlatform == TargetPlatform.iOS) {
        platform = 'ios';
      } else if (defaultTargetPlatform == TargetPlatform.macOS) {
        platform = 'macos';
      } else if (defaultTargetPlatform == TargetPlatform.windows) {
        platform = 'windows';
      } else {
        platform = 'unknown';
      }

      await Supabase.instance.client.from('profiles').upsert({
        'user_id': user.id,
        'fcm_token': token,
        'platform': platform,
        'device_code': Globals.deviceCode,
      }, onConflict: 'user_id,device_code');

      log("Successfully synced FCM token to Supabase.");
    } catch (e) {
      log("Error syncing token to Supabase: $e");
    }
  }

  // ── Database Realtime Notification Stream ──────────────────────────────────
  static final BehaviorSubject<List<Map<String, dynamic>>>
  _notificationsSubject = BehaviorSubject<List<Map<String, dynamic>>>.seeded(
    [],
  );

  static Stream<List<Map<String, dynamic>>> get notificationsStream =>
      _notificationsSubject.stream;

  static DateTime? get currentLastReadAt => lastNotificationReadAt.value;

  static final BehaviorSubject<int> _unreadCountSubject =
      BehaviorSubject<int>.seeded(0);

  /// Stream that emits the current unread count
  static Stream<int> get unreadCountStream => _unreadCountSubject.stream;

  /// Whether the initial lastNotificationReadAt value has been fetched from DB.
  /// Until this is true, we suppress showing total count as unread to avoid flash.
  static bool _lastReadAtLoaded = false;

  /// Triggered whenever notifications list or lastReadAt changes to update the count explicitly
  static void _recalculateUnreadCount() {
    final notifications = _notificationsSubject.valueOrNull ?? [];
    final lastReadAt = lastNotificationReadAt.value;

    int count = 0;
    if (notifications.isEmpty) {
      count = 0;
    } else if (lastReadAt == null && !_lastReadAtLoaded) {
      // lastNotificationReadAt hasn't been fetched from DB yet — show 0
      // to avoid briefly flashing the total notification count as unread.
      count = 0;
    } else if (lastReadAt == null) {
      count = notifications.length;
    } else {
      count = notifications.where((n) => isUnread(n, lastReadAt)).length;
    }

    if (_unreadCountSubject.valueOrNull != count) {
      log('NotificationService: Unread count updated to $count');
      _unreadCountSubject.add(count);
    }
  }

  /// Helper method to safely compare a notification's created_at with lastReadAt
  static bool isUnread(
    Map<String, dynamic> notification,
    DateTime? lastReadAt,
  ) {
    if (lastReadAt == null) return true;

    final createdAtStr = notification['created_at'] as String?;
    if (createdAtStr == null) return false;

    // Supabase often returns timestamps without generic 'Z' offsets.
    // If we parse them normally, Dart treats them as local time, breaking
    // comparisons for hours. Appending 'Z' forces it into UTC.
    final cleanStr = createdAtStr.endsWith('Z') || createdAtStr.contains('+')
        ? createdAtStr
        : '${createdAtStr}Z';

    final createdAt = DateTime.tryParse(cleanStr);
    if (createdAt == null) return false;

    return createdAt.toUtc().microsecondsSinceEpoch >
        lastReadAt.toUtc().microsecondsSinceEpoch;
  }

  static void initializeNotificationsStream() {
    // Cancel any existing auth subscription
    _authStateSubscription?.cancel();

    // Listen for auth state changes to start/stop the notification stream
    _authStateSubscription = Supabase.instance.client.auth.onAuthStateChange
        .listen((data) {
          final AuthChangeEvent event = data.event;
          final Session? session = data.session;

          log('NotificationService: Auth event: $event');

          if (session?.user != null) {
            // User is logged in, start or restart the streams
            _startStreamingNotifications(session!.user.id);
          } else {
            // User is logged out, stop the streams
            _stopStreamingNotifications();
          }
        });

    // Also check initial session
    final initialUser = Supabase.instance.client.auth.currentUser;
    if (initialUser != null) {
      _startStreamingNotifications(initialUser.id);
    }

    // Recalculate count whenever global variable changes
    lastNotificationReadAt.addListener(() {
      if (!_lastReadAtLoaded && lastNotificationReadAt.value != null) {
        _lastReadAtLoaded = true;
      }
      _recalculateUnreadCount();
    });
  }

  static void restartStream() {
    final user = Supabase.instance.client.auth.currentUser;
    if (user != null) {
      log('NotificationService: explicitly restarting stream...');
      _startStreamingNotifications(user.id);
    }
  }

  // ── Live in-app cards (web / macOS / Windows) ──────────────────────────────

  /// Notification ids already seen in this stream session. The first emission
  /// only seeds this set, so existing notifications never pop up as "new".
  static final Set<String> _knownNotificationIds = {};
  static bool _knownNotificationIdsSeeded = false;

  /// Rows older than this are never treated as live arrivals, which guards
  /// against older rows showing up later (e.g. once the profile id resolves).
  static const Duration _liveArrivalWindow = Duration(minutes: 5);

  static void _resetLiveArrivalTracking() {
    _knownNotificationIds.clear();
    _knownNotificationIdsSeeded = false;
    _approvalNoticeIds.clear();
    _approvalNoticesSeeded = false;
  }

  /// Approval-request notifications already seen (all platforms). The first
  /// emission only seeds this set.
  static final Set<String> _approvalNoticeIds = {};
  static bool _approvalNoticesSeeded = false;

  /// An approval request row arrived through the live stream: tell the
  /// encryption session now, so the admin's pop-up opens ahead of the push
  /// and the email (and also when the push is not delivered).
  static void _noticeApprovalRequests(List<Map<String, dynamic>> rows) {
    final approvals = [
      for (final n in rows)
        if (n['route_page'] == 'e2ee_approvals' && n['id'] != null) n,
    ];
    final seeded = _approvalNoticesSeeded;
    _approvalNoticesSeeded = true;
    final cutoff = DateTime.now().toUtc().subtract(_liveArrivalWindow);
    var fresh = false;
    for (final n in approvals) {
      if (!_approvalNoticeIds.add(n['id'].toString())) continue;
      final at = _parseCreatedAt(n['created_at']);
      if (seeded && at != null && at.isAfter(cutoff)) fresh = true;
    }
    if (fresh) E2eeSession.onApprovalSignal();
  }

  /// Hands notifications that arrived since the previous emission to the
  /// in-app notification controller. No-op on Android / iOS.
  static void _presentLiveArrivals(List<Map<String, dynamic>> notifications) {
    final controller = InAppNotificationController.instance;
    if (!controller.isSupported) return;

    final ids = <String>{
      for (final n in notifications)
        if (n['id'] != null) n['id'].toString(),
    };

    if (!_knownNotificationIdsSeeded) {
      _knownNotificationIds.addAll(ids);
      _knownNotificationIdsSeeded = true;
      debugPrint(
        'InAppNotification: tracking ${ids.length} existing notification(s); '
        'only new ones will pop up',
      );
      return;
    }

    final cutoff = DateTime.now().toUtc().subtract(_liveArrivalWindow);
    final fresh = notifications.where((n) {
      final id = n['id']?.toString();
      if (id == null || _knownNotificationIds.contains(id)) return false;
      final createdAt = _parseCreatedAt(n['created_at']);
      final isRecent = createdAt != null && createdAt.isAfter(cutoff);
      if (!isRecent) {
        debugPrint(
          'InAppNotification: ignoring $id, created_at ${n['created_at']} '
          'is not within the last ${_liveArrivalWindow.inMinutes} minutes',
        );
      }
      return isRecent;
    }).toList();

    _knownNotificationIds.addAll(ids);
    if (fresh.isNotEmpty) {
      log('NotificationService: ${fresh.length} live notification(s) arrived');
      controller.present(fresh);
    }
  }

  static DateTime? _parseCreatedAt(Object? value) {
    if (value == null) return null;
    final raw = value.toString();
    final clean = raw.endsWith('Z') || raw.contains('+') ? raw : '${raw}Z';
    return DateTime.tryParse(clean)?.toUtc();
  }

  static void _startStreamingNotifications(String authUserId) {
    log(
      'NotificationService: Starting database-backed notification stream (Independent of FCM permissions)',
    );
    log('NotificationService: Currently tracking Auth ID: $authUserId');

    _notificationsSubscription?.cancel();
    _resetLiveArrivalTracking();

    try {
      _notificationsSubscription = Supabase.instance.client
          .from('notifications')
          .stream(primaryKey: ['id'])
          .listen(
            (list) {
              // Dynamically get the current profile id whenever a change occurs
              final profileId = Globals.userDetails?.id;

              log(
                'NotificationService: Processing ${list.length} notifications from DB. ProfileID: $profileId',
              );

              // Filter by checking if send_to contains the user id (Auth UID or Profile ID)
              final filteredList = list.where((n) {
                final sendToRaw = n['send_to'];
                if (sendToRaw == null) return false;

                List<String> recipients = [];
                try {
                  if (sendToRaw is String) {
                    final decoded = jsonDecode(sendToRaw);
                    if (decoded is List) {
                      recipients = decoded.map((e) => e.toString()).toList();
                    }
                  } else if (sendToRaw is List) {
                    recipients = sendToRaw.map((e) => e.toString()).toList();
                  }
                } catch (e) {
                  log('NotificationService: Error parsing send_to: $e');
                  // Fallback to string contains if JSON parsing fails
                  return sendToRaw.toString().contains(authUserId) ||
                      (profileId != null &&
                          sendToRaw.toString().contains(profileId));
                }

                final isRecipient =
                    recipients.contains(authUserId) ||
                    (profileId != null && recipients.contains(profileId));
                return isRecipient;
              }).toList();

              log(
                'NotificationService: Filtered to ${filteredList.length} notifications for user',
              );

              // Sort by created_at descending (newest first)
              filteredList.sort((a, b) {
                final aTime = a['created_at'] != null
                    ? DateTime.tryParse(a['created_at'].toString())
                    : null;
                final bTime = b['created_at'] != null
                    ? DateTime.tryParse(b['created_at'].toString())
                    : null;
                if (aTime != null && bTime != null) {
                  return bTime.compareTo(aTime);
                }
                return 0;
              });

              _notificationsSubject.add(filteredList);
              _recalculateUnreadCount();
              _noticeApprovalRequests(filteredList);
              _presentLiveArrivals(filteredList);
            },
            onError: (error) {
              log('NotificationService: Error in notifications stream: $error');
            },
          );
    } catch (e) {
      log('NotificationService: Failed to start notifications stream: $e');
    }
  }

  static void _stopStreamingNotifications() {
    log('NotificationService: Stopping notification stream');
    _notificationsSubscription?.cancel();
    _notificationsSubscription = null;
    _lastReadAtLoaded = false;
    _resetLiveArrivalTracking();
    InAppNotificationController.instance.reset();
    _notificationsSubject.add([]);
    _recalculateUnreadCount();
  }

  static Future<void> markAllAsRead() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;

    final nowUtc = DateTime.now().toUtc();

    // Update global instant to update UI quickly
    lastNotificationReadAt.value = nowUtc;

    log(
      'NotificationService: Marking all notifications as read for User: ${user.id} at ${nowUtc.toIso8601String()}',
    );

    try {
      await Supabase.instance.client
          .from('last_notification_updated_at')
          .upsert({
            'id': user.id,
            'last_updated_at': lastNotificationReadAt.value?.toIso8601String(),
          });
      log(
        'NotificationService: Successfully updated last_notification_updated_at',
      );
    } catch (e) {
      log(
        'NotificationService: Error updating last_notification_updated_at: $e',
      );
    }
  }
}
