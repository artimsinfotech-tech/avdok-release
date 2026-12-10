import 'dart:async';
import 'dart:ui';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:pinput/pinput.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../services/auth_services.dart';
import 'pin_lock_marker_stub.dart'
    if (dart.library.js_interop) 'pin_lock_marker_web.dart'
    as lock_marker;
import '../../services/globals.dart';
import '../../services/pin_service.dart';
import '../../models/user_model.dart';
import '../../Global/toast/toast_service.dart';

/// Locks [child] after the signed-in user's configured period of inactivity.
///
/// Web & desktop only: this widget must NOT be mounted on Android or iOS.
/// `MaterialApp.builder` in `main.dart` gates it behind a platform check, so
/// mobile keeps using the biometric [LockScreenWrapper] instead.
///
/// The locked state is persisted, so reloading the web app cannot bypass an
/// active lock. The overlay is intentionally non-dismissible; users must enter
/// their PIN or sign out.
class UnlockByPin extends StatefulWidget {
  /// Requests a single app-wide PIN lock. Multiple requests while the overlay
  /// is already visible are ignored by the active lock-screen instance.
  static void requestLock() => _manualLockRequest.value++;

  static final ValueNotifier<int> _manualLockRequest = ValueNotifier<int>(0);

  static _UnlockByPinState? _activeState;

  /// Whether the PIN lock overlay is currently covering the app.
  static bool get isLocked => _activeState?._isLocked ?? false;

  /// Asks "close the app?" *inside* the lock overlay and resolves to the
  /// answer. Navigator dialogs render beneath this overlay (it wraps the
  /// Navigator), so while the app is locked they would be invisible. Only
  /// call when [isLocked]; returns true (close) if the lock is not mounted.
  static Future<bool> confirmCloseWhileLocked() =>
      _activeState?._askCloseConfirmation() ?? Future.value(true);

  /// Whether the app process started with a Supabase session already
  /// restored. Assigned once in `main()` before `runApp`; the widget cannot
  /// infer it later because it only mounts *after* authentication succeeds.
  ///
  /// Used to boot straight into the lock screen when the app was closed and
  /// reopened (or restarted) while signed in, while never demanding the PIN
  /// immediately after a sign-in performed during a running session. Reset
  /// to `false` when the user logs out, and recomputed on every launch.
  static bool signedInAtProcessStart = false;

  static const _requireOnLoginKeyPrefix = 'pin_required_on_login_';

  /// True from a sign-in until the PIN lock has had its say about it. Starts
  /// true when the process began signed out, and is raised again by every
  /// sign-out, so the next sign-in is recognised as a fresh login (as opposed
  /// to a restored session, a reload or a token refresh).
  static bool _loginPinPending = false;
  static StreamSubscription<AuthState>? _authSubscription;

  /// Call once from `main()` right after [signedInAtProcessStart] is set.
  /// Lets the lock tell a fresh login from a restored session.
  static void trackLogins() {
    _loginPinPending = !signedInAtProcessStart;
    _authSubscription?.cancel();
    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((
      state,
    ) {
      if (state.event == AuthChangeEvent.signedOut) _loginPinPending = true;
    });
  }

  /// Whether [userId] asked to enter their PIN after every sign-in on this
  /// device. Off unless the user switched it on in Settings → Security.
  static Future<bool> isPinRequiredOnLogin(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('$_requireOnLoginKeyPrefix$userId') ?? false;
  }

  static Future<void> setPinRequiredOnLogin(String userId, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value) {
      await prefs.setBool('$_requireOnLoginKeyPrefix$userId', true);
    } else {
      await prefs.remove('$_requireOnLoginKeyPrefix$userId');
    }
  }

  const UnlockByPin({super.key, required this.child, required this.onLogout});

  final Widget child;
  final Future<void> Function() onLogout;

  @override
  State<UnlockByPin> createState() => _UnlockByPinState();
}

class _UnlockByPinState extends State<UnlockByPin> with WidgetsBindingObserver {
  static const _lockedKeyPrefix = 'pin_screen_locked_';
  static const _lastActiveKeyPrefix = 'pin_last_active_';

  /// Whether the signed-in user has entered their correct PIN at least once
  /// since this app process started.
  ///
  /// Lives on the class rather than the State on purpose: it resets on every
  /// cold start, app restart and web reload (so the app always boots locked
  /// while a PIN is configured), but survives a logout -> login cycle within
  /// the same run so users are not asked twice right after signing in.
  static bool _identityVerifiedThisRun = false;

  final _pinController = TextEditingController();
  final _pinFocusNode = FocusNode();
  bool _isPinComplete = false;
  bool _isVerifying = false;

  SharedPreferences? _preferences;
  Timer? _timeoutTimer;
  String? _userId;
  bool _isLocked = false;
  bool _isLoggingOut = false;
  bool _showLogoutConfirmation = false;
  Completer<bool>? _closeCompleter;
  bool _isReady = false;
  bool _isLocking = false;
  String? _errorText;
  String? _inlineToastMessage;
  bool _toastIsError = true;

  String _lockedKeyFor(String userId) => '$_lockedKeyPrefix$userId';

  /// Whether a lock is recorded for [userId]: SharedPreferences, or on web
  /// also the sessionStorage copy (pin_lock_marker_web.dart). Either one
  /// keeps the app locked, so deleting one in DevTools is not enough.
  bool _readPersistedLock(SharedPreferences preferences, String userId) =>
      (preferences.getBool(_lockedKeyFor(userId)) ?? false) ||
      lock_marker.readLockMarker(userId);

  /// Records (or clears) the lock in every place [_readPersistedLock] reads.
  Future<void> _writePersistedLock(String userId, bool locked) async {
    lock_marker.writeLockMarker(userId, locked);
    await _preferences?.setBool(_lockedKeyFor(userId), locked);
  }

  String _lastActiveKeyFor(String userId) => '$_lastActiveKeyPrefix$userId';

  /// Whether the signed-in user has a PIN. The PIN itself is never on the
  /// device; it is checked by the server (see PinService).
  bool get _hasPin => Globals.userDetails?.hasPin ?? false;

  Duration? get _configuredTimeout {
    final minutes = Globals.userDetails?.screenTimeout;
    if (!_hasPin || minutes == null || minutes <= 0) return null;
    return Duration(minutes: minutes);
  }

  @override
  void initState() {
    super.initState();
    UnlockByPin._activeState = this;
    WidgetsBinding.instance.addObserver(this);
    Globals.userDetailsListenable.addListener(_handleUserChanged);
    UnlockByPin._manualLockRequest.addListener(_handleManualLockRequest);
    _pinController.addListener(_handlePinChanged);
    _initialize();
  }

  @override
  void dispose() {
    if (UnlockByPin._activeState == this) UnlockByPin._activeState = null;
    if (_closeCompleter?.isCompleted == false) _closeCompleter!.complete(false);
    _timeoutTimer?.cancel();
    _pinController.removeListener(_handlePinChanged);
    _pinController.dispose();
    _pinFocusNode.dispose();
    Globals.userDetailsListenable.removeListener(_handleUserChanged);
    UnlockByPin._manualLockRequest.removeListener(_handleManualLockRequest);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _handlePinChanged() {
    final isComplete = _pinController.text.length == 4;
    if (_isPinComplete != isComplete) {
      setState(() => _isPinComplete = isComplete);
    }
  }

  Future<void> _initialize() async {
    _preferences = await SharedPreferences.getInstance();
    if (!mounted) return;
    await _applyUserConfiguration();
    if (mounted) setState(() => _isReady = true);
  }

  void _handleUserChanged() {
    unawaited(_applyUserConfiguration());
  }

  Future<bool> _askCloseConfirmation() {
    final pending = _closeCompleter;
    if (pending != null && !pending.isCompleted) return pending.future;
    final completer = Completer<bool>();
    _closeCompleter = completer;
    setState(() {});
    return completer.future;
  }

  void _answerCloseConfirmation(bool close) {
    final completer = _closeCompleter;
    _closeCompleter = null;
    if (mounted) setState(() {});
    if (completer != null && !completer.isCompleted) completer.complete(close);
  }

  void _handleManualLockRequest() {
    unawaited(_lock(message: 'App locked.'));
  }

  Future<void> _applyUserConfiguration() async {
    final nextUserId = AuthService.currentUser?.id;
    final wasLocked = _isLocked && _userId == nextUserId;

    _timeoutTimer?.cancel();
    _userId = nextUserId;

    // The PIN alone decides whether content must be protected; screen_timeout
    // only drives the additional inactivity re-lock.
    if (nextUserId == null || nextUserId.isEmpty || !_hasPin) {
      // A user without a PIN has nothing to lock; the login is settled. While
      // the profile is still loading, keep waiting.
      if (nextUserId != null && Globals.userDetails != null) {
        UnlockByPin._loginPinPending = false;
      }
      if (mounted) {
        setState(() {
          _isLocked = false;
          _errorText = null;
        });
      }
      return;
    }

    final preferences = _preferences ?? await SharedPreferences.getInstance();
    _preferences = preferences;
    final timeout = _configuredTimeout;
    // Desktop upgrading from the plain-text PIN: keep an offline copy.
    unawaited(PinService.adoptLegacyPin(nextUserId));

    // An active lock (manual, inactivity or persisted across a reload) can
    // only be cleared by entering the PIN or logging out. Lifecycle resumes
    // and user-details refreshes re-run this method, so they must never
    // unlock on their own.
    var shouldLock = wasLocked || _readPersistedLock(preferences, nextUserId);
    // Fresh sign-in with "Ask for PIN after every login" switched on: lock
    // straight away, exactly like the inactivity lock. The pending flag is
    // consumed here either way, so switching the option on later in the
    // session never locks retroactively.
    if (UnlockByPin._loginPinPending) {
      UnlockByPin._loginPinPending = false;
      if (!shouldLock &&
          (preferences.getBool(
                '${UnlockByPin._requireOnLoginKeyPrefix}$nextUserId',
              ) ??
              false)) {
        shouldLock = true;
      }
    }
    if (shouldLock) {
      // Already locked; nothing else to evaluate.
    } else if (!_identityVerifiedThisRun) {
      // The PIN screen greets the user only when the process itself started
      // with a restored session — i.e. the app was closed & reopened or
      // restarted while still signed in.
      //
      // - Signing in during a running session never demands the PIN right
      //   away; the lock comes back via the screen timeout instead.
      // - Web never boot-locks: browser reloads are routine there, so only
      //   the configured screen timeout may engage the lock.
      shouldLock = UnlockByPin.signedInAtProcessStart && !kIsWeb;
    } else if (timeout != null) {
      final lastActiveMilliseconds = preferences.getInt(
        _lastActiveKeyFor(nextUserId),
      );
      final lastActive = lastActiveMilliseconds == null
          ? DateTime.now()
          : DateTime.fromMillisecondsSinceEpoch(lastActiveMilliseconds);
      shouldLock = DateTime.now().difference(lastActive) >= timeout;
    }

    if (!mounted || _userId != nextUserId) return;
    if (mounted) {
      setState(() {
        _isLocked = shouldLock;
        _errorText = null;
      });
    }
    if (shouldLock && !wasLocked) {
      // App was opened straight into a locked session (fresh launch,
      // persisted lock or an expired inactivity window). Inform the user why
      // the lock is showing.
      _showToast('App locked. Enter your PIN to continue.', isError: false);
    }

    if (shouldLock) {
      await _writePersistedLock(nextUserId, true);
      _requestPinFocus();
    } else {
      await _recordActivity();
    }
  }

  Future<void> _recordActivity() async {
    if (_isLocked || _configuredTimeout == null || _userId == null) return;

    final userId = _userId!;
    final timeout = _configuredTimeout!;
    final now = DateTime.now();
    await _preferences?.setInt(
      _lastActiveKeyFor(userId),
      now.millisecondsSinceEpoch,
    );
    if (mounted && !_isLocked && _userId == userId) {
      _scheduleTimeout(timeout);
    }
  }

  void _scheduleTimeout(Duration duration) {
    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(duration, () => unawaited(_lock()));
  }

  void _handleInteraction([PointerEvent? _]) {
    if (!_isLocked) unawaited(_recordActivity());
  }

  Future<void> _lock({String message = 'Locked due to inactivity.'}) async {
    // This is an overlay rather than a Navigator dialog. Keep one instance
    // visible even if the timer, lifecycle handler, and manual lock request
    // arrive at nearly the same time.
    if (_isLocked || _isLocking || !mounted || !_hasPin || _userId == null) {
      return;
    }

    _isLocking = true;
    final userId = _userId!;
    try {
      await _writePersistedLock(userId, true);
      if (!mounted || _userId != userId || _isLocked) return;
      setState(() {
        _isLocked = true;
        _errorText = null;
        _pinController.clear();
      });
      _showToast(message, isError: false);
      _requestPinFocus();
    } finally {
      _isLocking = false;
    }
  }

  void _requestPinFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _isLocked) _pinFocusNode.requestFocus();
    });
  }

  void _showToast(String message, {bool isError = true}) {
    if (!mounted) return;
    setState(() {
      _inlineToastMessage = message;
      _toastIsError = isError;
    });
  }

  Future<void> _unlock() async {
    if (!_isPinComplete || _isVerifying) return;

    final userId = _userId;
    if (userId == null) return;

    setState(() => _isVerifying = true);
    final check = await PinService.verify(userId, _pinController.text.trim());
    if (!mounted) return;
    setState(() => _isVerifying = false);
    if (_userId != userId) return;

    if (check.status == PinCheckStatus.noPin) {
      // PIN removed on another device: nothing left to protect with.
      final user = Globals.userDetails;
      if (user != null && user.hasPin) {
        Globals.userDetails = UserModel.fromJson(
          user.toJson()
            ..['pin'] = null
            ..['pin_enabled'] = false,
        );
      }
    } else if (check.status != PinCheckStatus.ok) {
      final message = switch (check.status) {
        PinCheckStatus.wrong =>
          check.attemptsLeft != null && check.attemptsLeft! <= 2
              ? 'Incorrect PIN. ${check.attemptsLeft} '
                    '${check.attemptsLeft == 1 ? 'try' : 'tries'} left.'
              : 'Incorrect PIN. Please try again.',
        PinCheckStatus.locked =>
          'Too many wrong attempts. Try again in '
              '${_minutes(check.retryAfter)}.',
        PinCheckStatus.offline => 'No internet connection. Connect to unlock.',
        _ => check.message ?? 'Could not check your PIN. Please try again.',
      };
      setState(() => _errorText = message);
      _showToast(message);
      _pinController.clear();
      _requestPinFocus();
      return;
    }

    // Mark this run as verified before persisting, so subsequent config or
    // lifecycle refreshes do not force the lock screen back on.
    _identityVerifiedThisRun = true;
    await _writePersistedLock(userId, false);
    await _preferences?.setInt(
      _lastActiveKeyFor(userId),
      DateTime.now().millisecondsSinceEpoch,
    );
    if (!mounted || _userId != userId) return;
    setState(() {
      _isLocked = false;
      _errorText = null;
      _inlineToastMessage = null;
      _pinController.clear();
    });
    final timeout = _configuredTimeout;
    if (timeout != null) _scheduleTimeout(timeout);
  }

  static String _minutes(Duration? d) {
    final m = ((d ?? const Duration(minutes: 10)).inSeconds / 60).ceil();
    return m <= 1 ? '1 minute' : '$m minutes';
  }

  void _logout() {
    if (_isLoggingOut || !mounted) return;
    setState(() => _showLogoutConfirmation = true);
  }

  void _dismissLogoutConfirmation() {
    if (_isLoggingOut) return;
    setState(() => _showLogoutConfirmation = false);
  }

  Future<void> _confirmLogout() async {
    if (_isLoggingOut) return;

    // Dismiss the confirmation immediately. The lock overlay remains visible
    // until the sign-out has completed, so protected content is never exposed.
    setState(() {
      _isLoggingOut = true;
      _showLogoutConfirmation = false;
    });

    try {
      final userId = _userId;
      if (userId != null) {
        lock_marker.writeLockMarker(userId, false);
        await _preferences?.remove(_lockedKeyFor(userId));
        await _preferences?.remove(_lastActiveKeyFor(userId));
      }
      // The "booted with a restored session" state ends the moment the user
      // chooses to sign out, so signing back in during this run is not
      // greeted with the PIN lock.
      UnlockByPin.signedInAtProcessStart = false;
      await widget.onLogout();

      if (!mounted) return;
      setState(() {
        _isLocked = false;
        _isLoggingOut = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoggingOut = false;
        _showLogoutConfirmation = true;
      });
      ToastService.show(
        'Unable to log out. Please try again.',
        type: ToastType.error,
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_applyUserConfiguration());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      _timeoutTimer?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handleInteraction,
      onPointerMove: _handleInteraction,
      onPointerSignal: _handleInteraction,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (_isReady && _isLocked) _buildLockOverlay(context),
          if (_showLogoutConfirmation) _buildLogoutConfirmation(context),
          if (_closeCompleter != null) _buildCloseConfirmation(context),
          if (_inlineToastMessage != null) _buildInlineToast(),
        ],
      ),
    );
  }

  Widget _buildLogoutConfirmation(BuildContext context) {
    return _buildConfirmCard(
      context,
      icon: Icons.logout_rounded,
      title: 'Log Out',
      message:
          'Are you sure you want to log out? You will need to sign in again to access your account.',
      confirmLabel: 'Log Out',
      busyLabel: 'Logging out...',
      busy: _isLoggingOut,
      onCancel: _dismissLogoutConfirmation,
      onConfirm: _confirmLogout,
    );
  }

  Widget _buildCloseConfirmation(BuildContext context) {
    return _buildConfirmCard(
      context,
      icon: Icons.exit_to_app_rounded,
      title: 'Close Avdok?',
      message: 'Are you sure you want to close the application?',
      confirmLabel: 'Close',
      busyLabel: 'Closing...',
      busy: false,
      onCancel: () => _answerCloseConfirmation(false),
      onConfirm: () => _answerCloseConfirmation(true),
    );
  }

  Widget _buildConfirmCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String message,
    required String confirmLabel,
    required String busyLabel,
    required bool busy,
    required VoidCallback onCancel,
    required VoidCallback onConfirm,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Positioned.fill(
      child: Material(
        color: Colors.transparent,
        child: ColoredBox(
          color: Colors.black.withValues(alpha: 0.5),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Card(
                margin: const EdgeInsets.all(24),
                elevation: 20,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: scheme.error.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(icon, color: scheme.error, size: 32),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        title,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: busy ? null : onCancel,
                              child: const Text('Cancel'),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: busy ? null : onConfirm,
                              icon: busy
                                  ? const SizedBox.square(
                                      dimension: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Icon(icon),
                              label: Text(busy ? busyLabel : confirmLabel),
                              style: FilledButton.styleFrom(
                                backgroundColor: scheme.error,
                                foregroundColor: scheme.onError,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLockOverlay(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    // The lock sits above the app's Navigator (MaterialApp.builder), so it
    // brings its own Overlay: the PIN field (an EditableText) needs one, and
    // without it every keystroke threw "No Overlay widget found".
    return Positioned.fill(
      child: Overlay.wrap(
        child: Material(
          color: Colors.transparent,
          child: Stack(
            fit: StackFit.expand,
            children: [
              BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: ColoredBox(color: scheme.scrim.withValues(alpha: 0.42)),
              ),
              PopScope(
                canPop: false,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: Card(
                            elevation: 20,
                            shadowColor: Colors.black.withValues(alpha: 0.28),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(32),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 72,
                                    height: 72,
                                    decoration: BoxDecoration(
                                      color: scheme.primaryContainer,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      Icons.lock_rounded,
                                      size: 36,
                                      color: scheme.onPrimaryContainer,
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                  Text(
                                    'App Locked',
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Enter your 4-digit PIN to continue',
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                  const SizedBox(height: 32),
                                  _buildPinInput(context),
                                  if (_errorText != null) ...[
                                    const SizedBox(height: 12),
                                    Text(
                                      _errorText!,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: scheme.error),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                  const SizedBox(height: 28),
                                  MouseRegion(
                                    cursor: _isPinComplete
                                        ? SystemMouseCursors.click
                                        : SystemMouseCursors.basic,
                                    child: SizedBox(
                                      width: double.infinity,
                                      child: ElevatedButton.icon(
                                        onPressed:
                                            _isPinComplete && !_isVerifying
                                            ? _unlock
                                            : null,
                                        icon: _isVerifying
                                            ? const SizedBox(
                                                width: 18,
                                                height: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              )
                                            : const Icon(
                                                Icons.lock_open_rounded,
                                                size: 20,
                                              ),
                                        label: Text(
                                          _isVerifying ? 'Checking…' : 'Unlock',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: scheme.primary,
                                          foregroundColor: scheme.onPrimary,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 24,
                                            vertical: 16,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Divider(
                                          color: scheme.outline.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                        ),
                                        child: Text(
                                          'or',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Divider(
                                          color: scheme.outline.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  MouseRegion(
                                    cursor: _isLoggingOut
                                        ? SystemMouseCursors.basic
                                        : SystemMouseCursors.click,
                                    child: SizedBox(
                                      width: double.infinity,
                                      child: ElevatedButton.icon(
                                        onPressed: _isLoggingOut
                                            ? null
                                            : _logout,
                                        icon: _isLoggingOut
                                            ? const SizedBox.square(
                                                dimension: 16,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              )
                                            : const Icon(
                                                Icons.logout_rounded,
                                                size: 20,
                                              ),
                                        label: Text(
                                          _isLoggingOut
                                              ? 'Logging out...'
                                              : 'Log out',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: scheme.error,
                                          foregroundColor: scheme.onError,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 24,
                                            vertical: 16,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInlineToast() {
    final isCompact = AppBreakpoints.isCompact(context);

    return Positioned(
      bottom: 30,
      right: isCompact ? null : 30,
      left: isCompact ? 30 : null,
      width: isCompact ? MediaQuery.sizeOf(context).width - 60 : null,
      child: IgnorePointer(
        child: _PinLockToast(
          message: _inlineToastMessage!,
          isError: _toastIsError,
          onDismissed: () {
            if (mounted) setState(() => _inlineToastMessage = null);
          },
        ),
      ),
    );
  }

  Widget _buildPinInput(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Pinput(
      controller: _pinController,
      focusNode: _pinFocusNode,
      length: 4,
      autofocus: true,
      closeKeyboardWhenCompleted: false,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      obscureText: true,
      obscuringCharacter: '●',
      forceErrorState: _errorText != null,
      errorTextStyle: const TextStyle(height: 0, fontSize: 0),
      errorPinTheme: PinTheme(
        width: 48,
        height: 48,
        textStyle: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.error, width: 2),
        ),
      ),
      defaultPinTheme: PinTheme(
        width: 48,
        height: 48,
        textStyle: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.outline),
        ),
      ),
      focusedPinTheme: PinTheme(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: scheme.primary, width: 2),
        ),
      ),
      onChanged: (value) {
        if (_errorText != null) {
          setState(() => _errorText = null);
        }
      },
      onSubmitted: (_) {
        if (_isPinComplete) _unlock();
      },
    );
  }
}

class _PinLockToast extends StatefulWidget {
  const _PinLockToast({
    required this.message,
    required this.onDismissed,
    this.isError = true,
  });

  final String message;
  final VoidCallback onDismissed;
  final bool isError;

  @override
  State<_PinLockToast> createState() => _PinLockToastState();
}

class _PinLockToastState extends State<_PinLockToast>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<Offset> _offsetAnimation;
  late final Animation<double> _opacityAnimation;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    );
    _offsetAnimation = Tween<Offset>(
      begin: const Offset(1.2, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutBack));
    _opacityAnimation = Tween<double>(
      begin: 0,
      end: 1,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeIn));
    _controller.forward();
    _timer = Timer(const Duration(seconds: 4), _dismiss);
  }

  Future<void> _dismiss() async {
    if (_controller.status == AnimationStatus.reverse) return;
    await _controller.reverse();
    if (mounted) widget.onDismissed();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final accentColor = widget.isError ? Colors.red : colorScheme.primary;
    final toastIcon = widget.isError ? Icons.error : Icons.lock_rounded;

    return SlideTransition(
      position: _offsetAnimation,
      child: FadeTransition(
        opacity: _opacityAnimation,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.8,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: accentColor.withValues(alpha: 0.5),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.3 : 0.08,
                ),
                blurRadius: 15,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(toastIcon, color: accentColor, size: 22),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  widget.message,
                  style: TextStyle(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                    fontSize: 14,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
