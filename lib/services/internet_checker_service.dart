import 'dart:async';

import 'package:avdok/database/sync_to_drift_and_subscribe.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/notification_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:internet_connection_checker_plus/internet_connection_checker_plus.dart';

/// Monitors real internet reachability rather than only Wi-Fi/mobile signal.
///
/// A transport can remain connected while its upstream internet access is lost,
/// so the checker performs periodic HTTP probes as well as reacting immediately
/// to network-interface changes. A short grace check prevents brief hand-offs
/// between Wi-Fi and mobile data from flashing the offline banner.
class InternetCheckerService with WidgetsBindingObserver {
  InternetCheckerService._();

  static const _checkInterval = Duration(seconds: 6);
  static const _watchdogInterval = Duration(seconds: 15);
  static const _offlineGracePeriod = Duration(seconds: 1);
  static const _requestTimeout = Duration(seconds: 2);

  /// A failed quick probe is tried once more with this much time before the
  /// app counts as offline. The first connections after the app starts —
  /// DNS, TCP and TLS all cold, on a phone or simulator still busy starting
  /// up — can take several seconds; the 2 s probe alone then reported "No
  /// internet connection" and blocked the first download although the
  /// network was fine (measured: ~7 s to the first TLS handshake).
  static const _patientRequestTimeout = Duration(seconds: 8);

  static InternetCheckerService? _instance;
  static late InternetConnection _checker;

  /// Same endpoints as [_checker], with [_patientRequestTimeout]. Only ever
  /// asked once at a time (never listened to), so it runs no timers.
  static late InternetConnection _patientChecker;

  /// Probe reachability now, rather than relying on the last connectivity event.
  static Future<bool> hasInternetAccess() async {
    if (_instance == null) init();
    return await _instance!._pingCheck() ||
        await _instance!._patientPingCheck();
  }

  static List<InternetCheckOption> _checkOptions(Duration timeout) => [
    InternetCheckOption(
      uri: Uri.parse('https://one.one.one.one'),
      timeout: timeout,
      headers: const {'Cache-Control': 'no-cache'},
      responseStatusFn: _isReachableResponse,
    ),
    InternetCheckOption(
      uri: Uri.parse('https://ivsqcyizadybkkhqzpwp.supabase.co/auth/v1/health'),
      timeout: timeout,
      headers: const {'Cache-Control': 'no-cache'},
      responseStatusFn: _isReachableResponse,
    ),
  ];

  StreamSubscription<InternetStatus>? _statusSubscription;
  Timer? _watchdog;
  int _checkGeneration = 0;

  /// Initializes the process-wide monitor. Repeated calls are ignored.
  static void init() {
    if (_instance != null) return;

    _checker = InternetConnection.createInstance(
      checkInterval: _checkInterval,
      useDefaultOptions: false,
      customCheckOptions: _checkOptions(_requestTimeout),
    );
    _patientChecker = InternetConnection.createInstance(
      useDefaultOptions: false,
      customCheckOptions: _checkOptions(_patientRequestTimeout),
    );

    final service = InternetCheckerService._();
    _instance = service;
    WidgetsBinding.instance.addObserver(service);
    unawaited(service._startMonitoring());
  }

  /// Any non-server-error response proves that the endpoint was reached.
  /// Requiring exactly 200 can incorrectly report offline for a harmless 3xx,
  /// 401, or 404 response even though the network is working.
  static bool _isReachableResponse(http.Response response) {
    return response.statusCode >= 200 && response.statusCode < 500;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_startMonitoring());
      case AppLifecycleState.paused || AppLifecycleState.detached:
        _pauseWatchdog();
      case AppLifecycleState.inactive || AppLifecycleState.hidden:
        break;
    }
  }

  Future<void> _startMonitoring() async {
    // Keep one subscription for the process lifetime. Repeatedly cancelling and
    // immediately re-listening can race with the package's asynchronous cleanup
    // and silently stop later connectivity events.
    _statusSubscription ??= _checker.onStatusChange.listen(
      _handleStatus,
      onError: (_, _) => unawaited(_forceCheck()),
    );

    _watchdog?.cancel();
    _watchdog = Timer.periodic(
      _watchdogInterval,
      (_) => unawaited(_forceCheck()),
    );

    // Do not wait for the stream's first event. This also refreshes stale state
    // immediately whenever the app returns to the foreground.
    unawaited(_forceCheck());
  }

  void _pauseWatchdog() {
    _watchdog?.cancel();
    _watchdog = null;
  }

  void _handleStatus(InternetStatus status) {
    switch (status) {
      case InternetStatus.connected:
        // Invalidate any pending offline confirmation before marking online.
        _checkGeneration++;
        _onOnline();
      case InternetStatus.disconnected:
        unawaited(_confirmOffline());
    }
  }

  /// Performs a fresh check independently of stream notifications.
  ///
  /// The watchdog covers upstream failures where the device remains associated
  /// with Wi-Fi and the operating system emits no connectivity-change event.
  Future<void> _forceCheck() async {
    final generation = ++_checkGeneration;
    final isOnline = await _pingCheck();
    if (generation != _checkGeneration) return;

    if (isOnline) {
      _onOnline();
      return;
    }

    await _confirmOffline(generation: generation);
  }

  /// Confirms a failed multi-endpoint probe once after a short grace period.
  Future<void> _confirmOffline({int? generation}) async {
    final checkGeneration = generation ?? ++_checkGeneration;

    await Future<void>.delayed(_offlineGracePeriod);
    if (checkGeneration != _checkGeneration) return;

    final recovered = await _patientPingCheck();
    if (checkGeneration != _checkGeneration) return;

    if (recovered) {
      _onOnline();
    } else if (Globals.internet.value) {
      Globals.internet.value = false;
    }
  }

  Future<bool> _pingCheck() async {
    try {
      return await _checker.hasInternetAccess;
    } catch (_) {
      return false;
    }
  }

  /// [_pingCheck] with more time per endpoint (see [_patientRequestTimeout]).
  Future<bool> _patientPingCheck() async {
    try {
      return await _patientChecker.hasInternetAccess;
    } catch (_) {
      return false;
    }
  }

  void _onOnline() {
    final wasOffline = !Globals.internet.value;
    if (wasOffline) {
      Globals.internet.value = true;
      // The sync also verifies and, if needed, rebuilds the Realtime
      // channels. Bypass the throttle: we know we were offline, so changes
      // may have been missed.
      unawaited(
        SyncToDriftAndSubscribe.requestSync(
          reason: 'internet restored',
          ignoreThrottle: true,
        ),
      );
      NotificationService.restartStream();
    }
  }
}
