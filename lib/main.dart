import 'package:avdok/Global/functions/notification_routing.dart';
import 'package:avdok/all_pages_and_component_tree/Encryption/e2ee_gate_overlay.dart';
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:avdok/services/notification_service.dart';
import 'package:avdok/Global/theme/app_theme.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/services/globals.dart';
import 'package:flutter/foundation.dart';
import 'package:avdok/Global/theme/theme_notifier.dart';
import 'package:avdok/Global/Components/in_app_notification_host.dart';
import 'package:avdok/Global/Components/lock_screen_wrapper.dart';
import 'package:avdok/Global/Components/tap_to_unfocus.dart';
import 'package:avdok/Global/Components/text_field_traversal.dart';
import 'package:avdok/Global/Components/unlock_by_pin.dart';
import 'package:avdok/services/biometric_service.dart';
import 'package:avdok/services/internet_checker_service.dart';
import 'package:avdok/services/auth_services.dart';
import 'package:avdok/services/e2ee/e2ee_session.dart';
import 'package:avdok/services/app_update/app_update_service.dart';
import 'package:avdok/services/macos_sandbox_migration.dart';
import 'package:avdok/Global/Components/app_update_banner.dart';
import 'package:avdok/database/sync_to_drift_and_subscribe.dart';
import 'package:avdok/all_pages_and_component_tree/Onboarding/Common/onboarding_page.dart';
import 'package:avdok/all_pages_and_component_tree/Home/Common/adaptive_home_page.dart';
import 'package:avdok/Global/Components/connectivity_banner.dart';
import 'package:avdok/Global/Components/subscription_expiry_banner.dart';
import 'package:avdok/firebase_options.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:window_manager/window_manager.dart';
import 'package:avdok/Global/close_confirmation.dart';
import 'package:avdok/Global/Components/confirmation_dialog.dart';

// Global singleton for the theme notifier
final themeNotifier = ThemeNotifier();
const Size _desktopDefaultWindowSize = Size(1600, 960);

bool _isIgnorablePdfViewerCloseException(Object error) {
  return error is MissingPluginException &&
      (error.message?.contains('closeDocument') ?? false) &&
      (error.message?.contains('syncfusion_flutter_pdfviewer') ?? false);
}

/// Longest a launch step that may wait on the network or the system can hold
/// the launch screen.
const Duration _launchStepLimit = Duration(seconds: 15);

Future<void> main() async {
  // Preserve the native splash screen during initialization
  final widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  // Native splash on Android / iOS / desktop only. Web has none set up
  // (web/index.html), and the plugin's web removal throws ("Could not run
  // the JS command removeSplashFromWeb()"). preserve() holds back the first
  // frame until remove(), so the two must be skipped together.
  if (!kIsWeb) FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);

  // macOS: an update an earlier run downloaded and installed in the
  // background but that was never swapped in (the helper that does it when the
  // app quits did not get to run: a reboot, a crash, a force-quit) is applied
  // now, before anything else starts. The app hands over to the helper and
  // reopens as the new version. No-op on every other platform.
  if (await AppUpdateService.instance.applyPendingAtLaunch()) return;

  // macOS: the app is no longer sandboxed (in-app updates), so carry the saved
  // preferences over from the old sandbox container before anything reads them.
  await MacosSandboxMigration.run();

  // Initialize Globals early so we can access stored preferences
  await Globals.init();
  debugPrint('Globals initialized.');

  // Initialize window_manager for desktop platforms
  if (!kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
    await windowManager.ensureInitialized();
  }

  if (!kIsWeb && (Platform.isMacOS || Platform.isWindows)) {
    // Restore the last window size, including compact layouts.
    final savedWidth = Globals.windowWidth;
    final savedHeight = Globals.windowHeight;

    Size windowSize = _desktopDefaultWindowSize;
    if (savedWidth != null &&
        savedHeight != null &&
        savedWidth > 0 &&
        savedHeight > 0) {
      windowSize = Size(savedWidth, savedHeight);
    }

    final windowOptions = WindowOptions(
      size: windowSize,
      center: true,
      skipTaskbar: false,
    );

    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  FlutterError.onError = (FlutterErrorDetails details) {
    if (_isIgnorablePdfViewerCloseException(details.exception)) {
      debugPrint(
        'Ignored Syncfusion PDF closeDocument MissingPluginException.',
      );
      return;
    }
    FlutterError.presentError(details);
  };

  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    if (_isIgnorablePdfViewerCloseException(error)) {
      debugPrint(
        'Ignored Syncfusion PDF closeDocument MissingPluginException.',
      );
      return true;
    }
    return false;
  };

  if (!kIsWeb && Platform.isAndroid) {
    // High refresh rate for Android (iOS uses CADisableMinimumFrameDurationOnPhone in Info.plist)
    try {
      await FlutterDisplayMode.setHighRefreshRate();
    } catch (e) {
      debugPrint('FlutterDisplayMode.setHighRefreshRate skipped: $e');
    }
  }

  await Supabase.initialize(
    url: 'https://ivsqcyizadybkkhqzpwp.supabase.co',
    anonKey:
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Iml2c3FjeWl6YWR5YmtraHF6cHdwIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NDYwMzEzNTMsImV4cCI6MjA2MTYwNzM1M30.cjmIIxNOiOmfcgn7ZHrYoS5Vx5CKCXOI7Y5IRd_U_hc',
  );

  // An account with the starting password must choose its own first (also
  // before it has a firm, when no sync would raise the screen).
  E2eeSession.watchStartingPassword();
  // Admins: members waiting for encryption approval pop up while the app is
  // open.
  E2eeSession.watchApprovals();

  // Restore the signed-in user's profile BEFORE the first frame.
  //
  // Web Google sign-in redirects the browser away and back, so the app cold
  // starts holding a valid Supabase session but empty `Globals` —
  // OnboardingPage is gone and never runs its post-login fetch. HomePageWeb
  // keys its initial sync off `Globals.userDetails?.firmCreated`, so without
  // this the user lands on an empty dashboard and no sync ever fires.
  //
  // Bounded: the launch screen stays up until main() ends, so a request that
  // never answers (bad network, a login refresh that hangs) must not keep the
  // app on the logo for good. Past the limit the app opens and the restore
  // finishes in the background.
  if (AuthService.currentUser != null && Globals.userDetails == null) {
    try {
      await AuthService.loadSessionIntoGlobals().timeout(
        _launchStepLimit,
      );
      debugPrint('Session bootstrap: restored profile after redirect.');
    } on TimeoutException {
      debugPrint('Session bootstrap: still running, opening the app anyway.');
    } catch (e) {
      debugPrint('Session bootstrap failed: $e');
    }
  }

  // Snapshot whether the process started with a restored session, BEFORE the
  // first frame. The PIN lock boots locked only in that case — signing in
  // during a running session must never demand the PIN right away, and web
  // relies solely on the screen timeout.
  UnlockByPin.signedInAtProcessStart = AuthService.currentUser != null;
  UnlockByPin.trackLogins();

  // Onboarding wipes the local Drift tables before handing off to the browser,
  // so if the redirect restarted us mid-login the sync we still owe has to be a
  // full one — an incremental pass would leave every table empty.
  if (Globals.pendingInitialSync) {
    Globals.afterlogin.value = true;
  }

  // Fetch or Generate Device Identifier
  String? existingCode = Globals.deviceCode;
  if (existingCode == null || existingCode.isEmpty) {
    debugPrint('No existing deviceCode found. Fetching or generating one...');
    final deviceInfo = DeviceInfoPlugin();
    String? platformCode;

    try {
      if (kIsWeb) {
        // UserAgent is often non-unique or generic (especially in some WASM builds)
        // We'll prefer a UUID for Web regardless to ensure uniqueness.
        platformCode = null;
      } else if (Platform.isAndroid) {
        final androidInfo = await deviceInfo.androidInfo.timeout(
          _launchStepLimit,
        );
        platformCode = androidInfo.id;
      } else if (Platform.isIOS) {
        final iosInfo = await deviceInfo.iosInfo.timeout(_launchStepLimit);
        platformCode = iosInfo.identifierForVendor;
      } else if (Platform.isWindows) {
        final windowsInfo = await deviceInfo.windowsInfo;
        platformCode = windowsInfo.deviceId;
      } else if (Platform.isMacOS) {
        final macDeviceInfo = await deviceInfo.macOsInfo;
        platformCode = macDeviceInfo.systemGUID;
      }
    } catch (e) {
      debugPrint('Error fetching platform device info: $e');
    }

    // Force generation if platform retrieval failed, is Web, or returned generic info
    if (platformCode == null ||
        platformCode.isEmpty ||
        platformCode == 'web_user') {
      platformCode = const Uuid().v4();
      debugPrint('Generated new persistent device code: $platformCode');
    }

    Globals.deviceCode = platformCode;
  } else {
    debugPrint('Using existing persistent deviceCode: $existingCode');
  }

  if (!kIsWeb) {
    if (Platform.isAndroid || Platform.isIOS) {
      await BiometricService.init();
    }
  }
  InternetCheckerService.init();

  // Initialize Firebase — must happen before runApp.
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    ).timeout(_launchStepLimit);
    debugPrint(
      'Firebase initialized successfully for ${kIsWeb ? 'Web' : 'Native'}',
    );
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      // Register the background handler early — must be before runApp.
      NotificationService.registerBackgroundHandler();
    }
  } catch (e) {
    debugPrint('Firebase initialization failed: $e');
  }

  runApp(const MyApp());

  // Web: the approval email's "Open Avdok" link (?open=e2ee_approvals)
  // opens the approve dialog once the user is signed in.
  unawaited(NotificationRouter.openFromWebLink());

  // Watch for a newer Avdok (web deploy / macOS + Windows release in the
  // `downloads` table). Shows AppUpdateBanner; no-op on Android / iOS.
  unawaited(AppUpdateService.instance.start());

  // Remove the native splash screen after Flutter is ready
  // (Not on web: see preserve() above.)
  if (!kIsWeb) FlutterNativeSplash.remove();
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WindowListener {
  // One shared instance: the policy keeps per-group traversal state.
  final _textFieldTraversalPolicy = TextFieldTraversalPolicy();

  DateTime _lastInteractionTime = DateTime.now();

  /// True while the "Close Avdok?" confirmation is on screen.
  bool _closeConfirmationOpen = false;

  @override
  void initState() {
    super.initState();
    SyncToDriftAndSubscribe.startAutoSync();
    if (kIsWeb) {
      registerWebCloseConfirmation();
    } else if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      windowManager.addListener(this);
      _initWindowManager();
    }
  }

  Future<void> _initWindowManager() async {
    await windowManager.setPreventClose(true);
  }

  @override
  void dispose() {
    if (!kIsWeb &&
        (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
      windowManager.removeListener(this);
    }
    super.dispose();
  }

  @override
  void onWindowClose() async {
    // A close confirmation is already showing: ignore repeated close clicks
    // instead of stacking another dialog on top.
    if (_closeConfirmationOpen) return;

    final context = ToastService.navigatorKey.currentContext;
    if (context == null) {
      await windowManager.destroy();
      return;
    }

    _closeConfirmationOpen = true;
    try {
      // While the PIN lock is up, a Navigator dialog would open *beneath* the
      // lock overlay (it wraps the Navigator) and be invisible, so the
      // confirmation is drawn inside the overlay instead.
      final bool shouldClose;
      if (UnlockByPin.isLocked) {
        shouldClose = await UnlockByPin.confirmCloseWhileLocked();
      } else {
        shouldClose =
            await ConfirmationDialog.show(
              context: context,
              title: 'Close Avdok?',
              message: 'Are you sure you want to close the application?',
              confirmText: 'Close',
              cancelText: 'Cancel',
              isDestructive: true,
              icon: Icons.exit_to_app_rounded,
              barrierDismissible: false,
              onConfirm: () {},
            ) ==
            true;
      }

      if (shouldClose) {
        await windowManager.destroy();
      }
    } finally {
      _closeConfirmationOpen = false;
    }
  }

  @override
  void onWindowResize() async {
    final size = await windowManager.getSize();
    if (size.width > 0 && size.height > 0) {
      Globals.windowWidth = size.width;
      Globals.windowHeight = size.height;
    }
  }

  void _handleInteraction([PointerEvent? event]) {
    final now = DateTime.now();
    final idleDuration = now.difference(_lastInteractionTime);

    // Backup trigger; the lifecycle observer handles normal resumes. The
    // sync verifies the realtime channels itself, so no separate subscribe.
    if (idleDuration >= SyncToDriftAndSubscribe.idleResyncAfter) {
      SyncToDriftAndSubscribe.requestSync(reason: 'idle, then interaction');
    }

    _lastInteractionTime = now;
  }

  Future<void> _logoutFromPinLock() async {
    await AuthService.signOut();
    if (Globals.afterlogin.value) {
      Globals.afterlogin.value = false;
    }

    final navigator = ToastService.navigatorKey.currentState;
    if (navigator == null) return;
    navigator.pushAndRemoveUntil(
      PageRouteBuilder<void>(
        pageBuilder: (context, animation, secondaryAnimation) =>
            const OnboardingPage(),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      ),
      (_) => false,
    );
  }

  Widget _getInitialHome() {
    final user = AuthService.currentUser;

    if (user != null) {
      return const AdaptiveHomePage();
    } else {
      return const OnboardingPage();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (context, currentMode, child) {
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _handleInteraction,
          onPointerSignal: _handleInteraction,
          onPointerHover:
              _handleInteraction, // Captures mouse movement without clicks
          child: MaterialApp(
            title: 'Avdok',
            debugShowCheckedModeBanner: false,
            navigatorKey: ToastService.navigatorKey,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: currentMode,
            builder: (context, child) {
              final biometricLockSupported =
                  !kIsWeb && (Platform.isAndroid || Platform.isIOS);
              // The PIN lock is a web/desktop feature only. Mobile devices use
              // the biometric LockScreenWrapper above instead; UnlockByPin is
              // never mounted on Android or iOS.
              final pinLockSupported =
                  kIsWeb ||
                  (!kIsWeb &&
                      (Platform.isWindows ||
                          Platform.isMacOS ||
                          Platform.isLinux));
              // End-to-end encryption screens (password, approval,
              // securing the firm). Inside the device locks, so a locked app
              // never shows them.
              final gated = E2eeGateOverlay(
                onLogout: _logoutFromPinLock,
                child: child ?? const SizedBox.shrink(),
              );
              final content = biometricLockSupported
                  ? LockScreenWrapper(child: gated)
                  : gated;
              // Live notification cards (web / macOS / Windows only). Mounted
              // inside the PIN lock so a locked screen never shows them.
              final withInAppNotifications = InAppNotificationHost(
                child: content,
              );
              final authenticatedContent =
                  AuthService.currentUser == null || !pinLockSupported
                  ? withInAppNotifications
                  : UnlockByPin(
                      onLogout: _logoutFromPinLock,
                      child: withInAppNotifications,
                    );
              // Wraps the root Navigator, so tapping empty space dismisses the
              // keyboard on every page, dialog and bottom sheet in the app.
              //
              // Tab / Shift+Tab only moves between text fields (never to the
              // sidebar, buttons, etc.); see TextFieldTraversalPolicy.
              return FocusTraversalGroup(
                policy: _textFieldTraversalPolicy,
                child: TapToUnfocus(
                  child: AppUpdateBanner(
                    child: SubscriptionExpiryBanner(
                      child: ConnectivityBanner(child: authenticatedContent),
                    ),
                  ),
                ),
              );
            },
            home: _getInitialHome(),
          ),
        );
      },
    );
  }
}
