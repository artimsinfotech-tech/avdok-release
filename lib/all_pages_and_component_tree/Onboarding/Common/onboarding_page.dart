import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:avdok/Global/theme/app_text_styles.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:pinput/pinput.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/services/auth_services.dart';
import 'package:avdok/services/e2ee/e2ee_login_kdf.dart';
import 'package:avdok/services/e2ee/e2ee_password.dart';
import 'package:avdok/services/e2ee/e2ee_session.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/member_pause.dart';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:avdok/Global/widgets/custom_textfield.dart';
import 'package:avdok/all_pages_and_component_tree/Home/Common/adaptive_home_page.dart';
import 'package:avdok/all_pages_and_component_tree/Onboarding/Phone/user_details_page.dart';
import 'package:avdok/all_pages_and_component_tree/Onboarding/Phone/firm_details_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

/// Sign in with email and password (the only way in). The password also
/// protects the user's encryption keys (see E2eePassword): it never leaves
/// the device, Supabase receives a secret derived from it.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

enum _Mode { login, signUp, confirm, setPassword, forgot, reset }

class _OnboardingPageState extends State<OnboardingPage>
    with SingleTickerProviderStateMixin {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  final _codeController = TextEditingController();
  var _mode = _Mode.login;
  String? _error;
  bool _busy = false;
  bool _hidePassword = true;
  bool _resending = false;
  Timer? _timer;
  int _countdown = 0;
  bool _navigating = false;

  /// A password reset is signing in: the post-sign-in routing waits until
  /// the new password is set.
  bool _resetting = false;

  /// Sign-up is verifying the email, then choosing the password. The code
  /// signs the new account in, but it is only routed on once the password is
  /// set, so the post-sign-in routing waits.
  bool _signingUp = false;
  StreamSubscription<AuthState>? _authSub;
  late AnimationController _floatController;
  late Animation<double> _floatAnimation;
  Timer? _carouselTimer;
  int _carouselIndex = 0;

  static final _emailRegex = RegExp(r'^[\w-\.+]+@([\w-]+\.)+[\w-]{2,}$');

  static const _carouselItems = [
    (
      svg: 'assets/Lawyer-amico.svg',
      title: 'Your Legal Practice, Simplified and Smarter',
      subtitle:
          'Manage cases, clients, documents, and billing\nall from a single powerful workspace.',
    ),
    (
      svg: 'assets/Lawyer-pana.svg',
      title: 'Stay Organized, Stay Ahead of Every Deadline',
      subtitle:
          'Track hearings, court dates, and client communications\nso nothing slips through the cracks.',
    ),
    (
      svg: 'assets/Interview-bro.svg',
      title: 'Manage All Appointments in One Place',
      subtitle:
          'Schedule client meetings, consultations, and follow-ups\neffortlessly from a single unified calendar.',
    ),
    (
      svg: 'assets/Documents-pana.svg',
      title: 'Access Your Files Anywhere, Anytime',
      subtitle:
          'Store, retrieve, and share case documents securely\nwith Avdok\'s built-in cloud storage.',
    ),
  ];

  @override
  void initState() {
    super.initState();
    // Clear global state on onboarding load to ensure a fresh session
    Globals.userDetails = null;
    Globals.firmDetails = null;
    Globals.afterlogin.value = true;
    // Persisted twin of `afterlogin`: the app may restart before the
    // post-sign-in sync ran. The local data is NOT wiped here: the same user
    // signing in again keeps it, and a different account's data is wiped at
    // sign-in (SyncToDriftAndSubscribe.prepareLocalDataFor).
    Globals.pendingInitialSync = true;

    _floatController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat(reverse: true);
    _floatAnimation = Tween<double>(begin: -15, end: 15).animate(
      CurvedAnimation(parent: _floatController, curve: Curves.easeInOut),
    );

    _carouselTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted) return;
      setState(
        () => _carouselIndex = (_carouselIndex + 1) % _carouselItems.length,
      );
    });

    // Every way in (password, confirmed sign-up) ends in this event;
    // _completeSignIn is idempotent.
    _authSub = Supabase.instance.client.auth.onAuthStateChange.listen((state) {
      if (state.event == AuthChangeEvent.signedIn &&
          state.session != null &&
          !_resetting &&
          !_signingUp) {
        _completeSignIn();
      }
    });
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    _codeController.dispose();
    _floatController.dispose();
    _carouselTimer?.cancel();
    _timer?.cancel();
    _authSub?.cancel();
    super.dispose();
  }

  String get _email => E2eeLoginKdf.normalizeEmail(_emailController.text);

  void _setMode(_Mode mode) {
    setState(() {
      _mode = mode;
      _error = null;
      _confirmController.clear();
      _codeController.clear();
    });
  }

  void _startTimer() {
    _timer?.cancel();
    setState(() => _countdown = 60);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return timer.cancel();
      if (_countdown <= 1) timer.cancel();
      setState(() => _countdown = _countdown > 0 ? _countdown - 1 : 0);
    });
  }

  String? _checkEmail() {
    if (_email.isEmpty) return 'Enter your email.';
    if (!_emailRegex.hasMatch(_email)) return 'Enter a valid email.';
    return null;
  }

  String _authMessage(Object e) {
    if (e is TimeoutException) {
      return 'The request timed out. Check your connection and try again.';
    }
    if (PausedAccountGuard.isPausedError(e)) return PausedAccountGuard.message;
    if (e is AuthException) {
      final m = e.message.toLowerCase();
      if (e.code == 'invalid_credentials' || m.contains('invalid login')) {
        return 'Wrong email or password.';
      }
      if (m.contains('rate limit') || e.statusCode == '429') {
        return 'Too many attempts. Wait a minute and try again.';
      }
      if (e.code == 'otp_expired' || m.contains('expired')) {
        return 'That code is wrong or has expired.';
      }
      return e.message;
    }
    return 'Something went wrong: $e';
  }

  Future<void> _logIn() async {
    final emailError = _checkEmail();
    if (emailError != null) return setState(() => _error = emailError);
    if (_passwordController.text.isEmpty) {
      return setState(() => _error = 'Enter your password.');
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await E2eePassword.signIn(_email, _passwordController.text);
      // The signed-in event routes on (_completeSignIn).
    } on AuthException catch (e) {
      if (!mounted) return;
      if (PausedAccountGuard.isPausedError(e)) {
        // Paused by an admin: explain in a dialog, not a field error.
        setState(() => _busy = false);
        PausedAccountGuard.showDialogWhenReady();
        return;
      }
      if (e.code == 'email_not_confirmed' ||
          e.message.toLowerCase().contains('not confirmed')) {
        // Created but never confirmed: send a fresh code.
        setState(() => _busy = false);
        _setMode(_Mode.confirm);
        unawaited(_resendCode());
        return;
      }
      setState(() {
        _busy = false;
        _error = _authMessage(e);
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _authMessage(e);
        });
      }
    }
  }

  /// Step 1 of creating an account: email only. Sends the 6-digit code; the
  /// account is made and routed on only after the code and a password.
  Future<void> _signUp() async {
    final emailError = _checkEmail();
    if (emailError != null) return setState(() => _error = emailError);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Already registered: no code, straight to Log in with the email kept.
      if (await E2eePassword.emailIsRegistered(_email) ||
          !await E2eePassword.startSignUp(_email)) {
        if (!mounted) return;
        setState(() => _busy = false);
        _setMode(_Mode.login);
        ToastService.show(
          'This email is already registered with Avdok. Please log in.',
          type: ToastType.error,
        );
        return;
      }
      if (!mounted) return;
      setState(() => _busy = false);
      _setMode(_Mode.confirm);
      _startTimer();
      ToastService.show('We sent a 6-digit code to $_email');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _authMessage(e);
        });
      }
    }
  }

  /// Step 2: the code proves the email. Next comes the password.
  Future<void> _verifyCode() async {
    if (_codeController.text.length != 6) {
      return setState(() => _error = 'Enter all 6 digits.');
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    // Before verifying: the code signs in, and that must not route on yet.
    _signingUp = true;
    try {
      await E2eePassword.verifySignUpCode(_email, _codeController.text);
      if (!mounted) return;
      _passwordController.clear();
      setState(() => _busy = false);
      _setMode(_Mode.setPassword);
    } catch (e) {
      _signingUp = false;
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _authMessage(e);
        });
      }
    }
  }

  /// Step 3: the password creates the account, which then signs in.
  Future<void> _createAccount() async {
    final pwError = E2eeLoginKdf.newPasswordError(
      _passwordController.text,
      _confirmController.text,
    );
    if (pwError != null) return setState(() => _error = pwError);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await E2eePassword.finishSignUp(_email, _passwordController.text);
      _signingUp = false;
      await _completeSignIn();
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _authMessage(e);
        });
      }
    }
  }

  /// Leaves the sign-up steps. A verified email without a password has a
  /// session that must not stay behind.
  Future<void> _cancelSignUp(_Mode back) async {
    final auth = Supabase.instance.client.auth;
    if (_signingUp && auth.currentSession != null) {
      try {
        await auth.signOut(scope: SignOutScope.local);
      } catch (_) {}
    }
    _signingUp = false;
    if (mounted) _setMode(back);
  }

  Future<void> _resendCode() async {
    if (_resending) return;
    setState(() => _resending = true);
    try {
      await E2eePassword.resendSignUpCode(_email);
      if (mounted) _startTimer();
      ToastService.show('Code sent to $_email');
    } catch (e) {
      if (mounted) setState(() => _error = _authMessage(e));
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  void _forgotPassword() {
    _setMode(_Mode.forgot);
  }

  Future<void> _sendResetCode() async {
    final emailError = _checkEmail();
    if (emailError != null) return setState(() => _error = emailError);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await E2eePassword.sendResetCode(_email);
      if (!mounted) return;
      setState(() => _busy = false);
      _setMode(_Mode.reset);
      _passwordController.clear();
      _startTimer();
      ToastService.show(
        'If $_email has an Avdok account, a code is on its way.',
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _authMessage(e);
        });
      }
    }
  }

  Future<void> _resendResetCode() async {
    if (_resending) return;
    setState(() => _resending = true);
    try {
      await E2eePassword.sendResetCode(_email);
      if (mounted) _startTimer();
      ToastService.show('Code sent to $_email');
    } catch (e) {
      if (mounted) setState(() => _error = _authMessage(e));
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  Future<void> _resetPassword() async {
    if (_codeController.text.length != 6) {
      return setState(() => _error = 'Enter the 6-digit code from the email.');
    }
    final pwError = E2eeLoginKdf.newPasswordError(
      _passwordController.text,
      _confirmController.text,
    );
    if (pwError != null) return setState(() => _error = pwError);
    setState(() {
      _busy = true;
      _error = null;
    });
    _resetting = true;
    try {
      await E2eePassword.resetWithCode(
        _email,
        _codeController.text,
        _passwordController.text,
      );
      // The reset code signed the user in; end that session so they sign in
      // again with the new password instead of landing on the dashboard.
      try {
        await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
      } catch (_) {}
      _resetting = false;
      if (!mounted) return;
      setState(() => _busy = false);
      _setMode(_Mode.login);
      _passwordController.clear();
      ToastService.show('Your password is reset. Please sign in.');
    } catch (e) {
      _resetting = false;
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _authMessage(e);
        });
      }
    }
  }

  /// Fetches (or creates) the user profile, then routes to the right screen.
  /// Safe to call more than once — only the first call proceeds.
  Future<void> _completeSignIn() async {
    if (_navigating) return;
    final authUser = AuthService.currentUser;
    if (authUser == null) return;
    _navigating = true;

    try {
      // Loads the profile (creating it on first sign-in) plus the firm into
      // Globals. Shared with the cold-start bootstrap in main().
      final profile = await AuthService.loadSessionIntoGlobals();
      if (profile == null) {
        // No session (or a developer account that was signed out again, which
        // shows its own dialog): back to the idle sign-in screen.
        _navigating = false;
        if (mounted) setState(() => _busy = false);
        return;
      }

      if (!mounted) return;
      final isCompact = AppBreakpoints.isCompact(context);

      // On compact screens, walk the user through dedicated pages.
      // On wider screens, AdaptiveHomePage (HomePageWeb) handles this via onboarding dialogs.
      if (isCompact && !profile.userDetailsCreated) {
        _goTo(const UserDetailsPage());
        return;
      }
      if (isCompact && !profile.firmCreated) {
        _goTo(const FirmDetailsPage());
        return;
      }

      // Page animation is decided by the theme: instant on desktop/web,
      // native transition on Android/iOS.
      _goTo(const AdaptiveHomePage());
      ToastService.show('Successfully signed in!');
    } catch (e) {
      _navigating = false;
      if (!mounted) return;
      setState(() => _busy = false);
      ToastService.show('Sign in failed: $e', type: ToastType.error);
    }
  }

  /// Replaces the login screen with [page]. An account that still has the
  /// starting password is asked to choose its own only once [page] is fully
  /// shown, so the "choose your password" screen never sits over the login
  /// screen while the app navigates behind it.
  void _goTo(Widget page) {
    final route = MaterialPageRoute<void>(builder: (_) => page);
    Navigator.of(context).pushReplacement(route);
    void show() => WidgetsBinding.instance.addPostFrameCallback(
      (_) => E2eeSession.showStartingPasswordIfNeeded(),
    );
    final animation = route.animation;
    if (animation == null || animation.isCompleted) {
      show();
      return;
    }
    void onStatus(AnimationStatus status) {
      if (status != AnimationStatus.completed) return;
      animation.removeStatusListener(onStatus);
      show();
    }

    animation.addStatusListener(onStatus);
  }

  @override
  Widget build(BuildContext context) {
    final isCompact = AppBreakpoints.isCompact(context);

    return PopScope(
      canPop: false,
      child: PhoneScaffold(
        body: SafeArea(
          child: !isCompact
              ? Row(
                  children: [
                    // Left: form panel
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 300),
                            child: _buildForm(context),
                          ),
                        ),
                      ),
                    ),
                    // Right: illustration panel
                    Expanded(
                      child: ClipRect(
                        child: Container(
                          color: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerLow,
                          child: Stack(
                            children: [
                              // Bubble decoration — top-right corner with float
                              AnimatedBuilder(
                                animation: _floatAnimation,
                                builder: (context, child) => Positioned(
                                  top: -400 + _floatAnimation.value,
                                  right: -300,
                                  child: child!,
                                ),
                                child: Container(
                                  width: 1000,
                                  height: 1000,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .tertiary
                                        .withValues(alpha: 0.1),
                                  ),
                                ),
                              ),
                              // Carousel: SVG + title + subtitle (fade)
                              Positioned.fill(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: AnimatedSwitcher(
                                        duration: const Duration(
                                          milliseconds: 600,
                                        ),
                                        transitionBuilder: (child, anim) =>
                                            FadeTransition(
                                              opacity: anim,
                                              child: child,
                                            ),
                                        child: Builder(
                                          key: ValueKey(_carouselIndex),
                                          builder: (context) {
                                            final item =
                                                _carouselItems[_carouselIndex];
                                            return Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                SvgPicture.asset(
                                                  item.svg,
                                                  fit: BoxFit.contain,
                                                  width: 520,
                                                  height: 520,
                                                ),
                                                const SizedBox(height: 16),
                                                Text(
                                                  item.title,
                                                  style:
                                                      GoogleFonts.playfairDisplay(
                                                        fontSize: 22,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: Theme.of(
                                                          context,
                                                        ).colorScheme.onSurface,
                                                        height: 1.3,
                                                      ),
                                                  textAlign: TextAlign.center,
                                                ),
                                                const SizedBox(height: 8),
                                                Text(
                                                  item.subtitle,
                                                  style: GoogleFonts.inter(
                                                    fontSize: 14,
                                                    color: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall
                                                        ?.color,
                                                    height: 1.6,
                                                  ),
                                                  textAlign: TextAlign.center,
                                                ),
                                              ],
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                    // Dot indicators
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 32,
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: List.generate(
                                          _carouselItems.length,
                                          (i) => AnimatedContainer(
                                            duration: const Duration(
                                              milliseconds: 300,
                                            ),
                                            margin: const EdgeInsets.symmetric(
                                              horizontal: 4,
                                            ),
                                            width: _carouselIndex == i ? 20 : 8,
                                            height: 8,
                                            decoration: BoxDecoration(
                                              color: _carouselIndex == i
                                                  ? Theme.of(
                                                      context,
                                                    ).colorScheme.primary
                                                  : Theme.of(context)
                                                        .colorScheme
                                                        .outline
                                                        .withValues(alpha: 0.4),
                                              borderRadius:
                                                  BorderRadius.circular(4),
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
                    ),
                  ],
                )
              // Phone: 40 px side padding, the form fills the width between.
              : Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 40),
                    child: SizedBox(
                      width: double.infinity,
                      child: _buildForm(context),
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context) {
    final body = switch (_mode) {
      _Mode.login => _buildLogin(context),
      _Mode.signUp => _buildSignUp(context),
      _Mode.confirm => _buildConfirm(context),
      _Mode.setPassword => _buildSetPassword(context),
      _Mode.forgot => _buildForgot(context),
      _Mode.reset => _buildReset(context),
    };
    // Text links (Forgot password?, Create an account, Log in, ...) show no
    // hover or press background: the pointer cursor is feedback enough.
    final theme = Theme.of(context);
    const noOverlay = ButtonStyle(
      overlayColor: WidgetStatePropertyAll(Colors.transparent),
      splashFactory: NoSplash.splashFactory,
    );
    return Theme(
      data: theme.copyWith(
        textButtonTheme: TextButtonThemeData(
          style: theme.textButtonTheme.style?.merge(noOverlay) ?? noOverlay,
        ),
      ),
      child: AutofillGroup(child: body),
    );
  }

  Widget _header(BuildContext context, String title, String subtitle) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          isDark
              ? 'lib/logo/Avdok_dark_mode.png'
              : 'lib/logo/Avdok_light_mode.png',
          height: 80,
          width: 80,
        ),
        const SizedBox(height: 5),
        Text(
          title,
          style: textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: textTheme.bodyLarge?.copyWith(
            color: textTheme.bodySmall?.color,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  InputDecoration _decoration(
    BuildContext context,
    String hint, {
    Widget? suffix,
  }) {
    return InputDecoration(
      isDense: true,
      hintText: hint,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      suffixIcon: suffix,
      suffixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 0),
    );
  }

  Widget _emailField(
    BuildContext context, {
    bool autofocus = true,
    VoidCallback? onSubmit,
  }) {
    return TextField(
      controller: _emailController,
      autofocus: autofocus,
      enabled: !_busy,
      style: Theme.of(context).textTheme.bodyMedium,
      textAlignVertical: TextAlignVertical.center,
      decoration: _decoration(context, 'Email'),
      keyboardType: TextInputType.emailAddress,
      textCapitalization: TextCapitalization.none,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: const [AutofillHints.email, AutofillHints.username],
      inputFormatters: [LowercaseFormatter()],
      textInputAction: onSubmit == null
          ? TextInputAction.next
          : TextInputAction.done,
      onSubmitted: onSubmit == null ? null : (_) => onSubmit(),
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
    );
  }

  Widget _passwordField(
    BuildContext context, {
    required TextEditingController controller,
    required String hint,
    required bool newPassword,
    VoidCallback? onSubmit,
  }) {
    return TextField(
      controller: controller,
      enabled: !_busy,
      obscureText: _hidePassword,
      style: Theme.of(context).textTheme.bodyMedium,
      textAlignVertical: TextAlignVertical.center,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: [
        newPassword ? AutofillHints.newPassword : AutofillHints.password,
      ],
      textInputAction: onSubmit == null
          ? TextInputAction.next
          : TextInputAction.done,
      onSubmitted: onSubmit == null ? null : (_) => onSubmit(),
      onChanged: (_) {
        if (_error != null) setState(() => _error = null);
      },
      decoration: _decoration(
        context,
        hint,
        suffix: IconButton(
          tooltip: _hidePassword ? 'Show password' : 'Hide password',
          iconSize: 18,
          // The default 48px tap target would make this field taller than the
          // email field; keep it smaller than the text line so heights match.
          padding: const EdgeInsets.all(8),
          constraints: const BoxConstraints(minWidth: 36, minHeight: 34),
          visualDensity: VisualDensity.compact,
          icon: Icon(
            _hidePassword
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
          ),
          onPressed: () => setState(() => _hidePassword = !_hidePassword),
        ),
      ),
    );
  }

  Widget _primaryButton(
    BuildContext context,
    String label,
    VoidCallback onPressed, {
    String? busyLabel,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      height: 40,
      child: ElevatedButton(
        onPressed: _busy ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: colorScheme.primary,
          foregroundColor: colorScheme.onPrimary,
          disabledBackgroundColor: colorScheme.primary.withValues(alpha: 0.6),
          disabledForegroundColor: colorScheme.onPrimary,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(
            fontFamily: AppTextStyles.fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        child: _busy
            ? Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colorScheme.onPrimary,
                    ),
                  ),
                  if (busyLabel != null) ...[
                    const SizedBox(width: 10),
                    Text(busyLabel),
                  ],
                ],
              )
            : Text(label),
      ),
    );
  }

  Widget _errorText(BuildContext context) {
    if (_error == null) return const SizedBox(height: 4);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Text(
        _error!,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Theme.of(context).colorScheme.error,
          fontSize: 13,
        ),
      ),
    );
  }

  Widget _switchLink(
    BuildContext context,
    String question,
    String action,
    VoidCallback onTap,
  ) {
    final textTheme = Theme.of(context).textTheme;
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(question, style: textTheme.bodySmall?.copyWith(fontSize: 13)),
        TextButton(
          onPressed: _busy ? null : onTap,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(0, 32),
          ),
          child: Text(
            action,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _buildLogin(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context, 'Welcome to Avdok', 'Sign in to your practice.'),
        _emailField(context),
        const SizedBox(height: 12),
        _passwordField(
          context,
          controller: _passwordController,
          hint: 'Password',
          newPassword: false,
          onSubmit: _logIn,
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _busy ? null : _forgotPassword,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              minimumSize: const Size(0, 34),
            ),
            child: Text(
              'Forgot password?',
              style: textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        _primaryButton(
          context,
          'Log in',
          _logIn,
          busyLabel: 'Signing in securely…',
        ),
        _errorText(context),
        const SizedBox(height: 8),
        _switchLink(
          context,
          'New to Avdok?',
          'Create an account',
          () => _setMode(_Mode.signUp),
        ),
        const SizedBox(height: 6),
        const _LegalLinks(),
        const SizedBox(height: 14),
        const _EncryptionBadge(),
      ],
    );
  }

  Widget _buildSignUp(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(
          context,
          'Create your account',
          "Enter your email and we'll send a code to verify it.",
        ),
        const SizedBox(height: 4),
        _emailField(context, onSubmit: _signUp),
        const SizedBox(height: 16),
        _primaryButton(
          context,
          'Send verification code',
          _signUp,
          busyLabel: 'Sending the code…',
        ),
        _errorText(context),
        const SizedBox(height: 8),
        _switchLink(
          context,
          'Already have an account?',
          'Log in',
          () => _setMode(_Mode.login),
        ),
        const SizedBox(height: 6),
        const _LegalLinks(),
        const SizedBox(height: 14),
        const _EncryptionBadge(),
      ],
    );
  }

  Widget _buildSetPassword(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(
          context,
          'Set your password',
          '$_email is verified. Choose a password to create your account.',
        ),
        _passwordField(
          context,
          controller: _passwordController,
          hint: 'Password (${E2eeLoginKdf.minPasswordLength}+ characters)',
          newPassword: true,
        ),
        const SizedBox(height: 12),
        _passwordField(
          context,
          controller: _confirmController,
          hint: 'Type the password again',
          newPassword: true,
          onSubmit: _createAccount,
        ),
        const SizedBox(height: 16),
        _primaryButton(
          context,
          'Create account',
          _createAccount,
          busyLabel: 'Creating your account…',
        ),
        _errorText(context),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy ? null : () => _cancelSignUp(_Mode.login),
          child: const Text('Back to log in'),
        ),
      ],
    );
  }

  Widget _buildConfirm(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final colorScheme = theme.colorScheme;
    PinTheme pin(Color border) => PinTheme(
      width: 42,
      height: 42,
      textStyle: textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(
          context,
          'Check your inbox',
          "We sent a 6-digit code to $_email. Check the spam folder too.",
        ),
        Center(
          child: Pinput(
            controller: _codeController,
            length: 6,
            autofocus: true,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            defaultPinTheme: pin(colorScheme.outline),
            focusedPinTheme: pin(colorScheme.tertiary),
            onCompleted: (_) => _verifyCode(),
          ),
        ),
        const SizedBox(height: 20),
        _primaryButton(context, 'Verify', _verifyCode, busyLabel: 'Verifying…'),
        _errorText(context),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _countdown > 0 || _resending || _busy ? null : _resendCode,
          child: Text(
            _countdown > 0
                ? 'Resend the code in ${_countdown}s'
                : 'Resend the code',
          ),
        ),
        TextButton(
          onPressed: _busy ? null : () => _cancelSignUp(_Mode.signUp),
          child: const Text('Use a different email'),
        ),
      ],
    );
  }

  Widget _buildForgot(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(
          context,
          'Forgot your password?',
          'Enter your email and we will send you a 6-digit code to choose a '
              'new password.',
        ),
        _emailField(context),
        const SizedBox(height: 16),
        _primaryButton(
          context,
          'Send code',
          _sendResetCode,
          busyLabel: 'Sending…',
        ),
        _errorText(context),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _busy ? null : () => _setMode(_Mode.login),
          child: const Text('Back to log in'),
        ),
      ],
    );
  }

  Widget _buildReset(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final colorScheme = theme.colorScheme;
    PinTheme pin(Color border) => PinTheme(
      width: 42,
      height: 42,
      textStyle: textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(
          context,
          'Choose a new password',
          'Enter the code we sent to $_email (check the spam folder too) '
              'and your new password.',
        ),
        Center(
          child: Pinput(
            controller: _codeController,
            length: 6,
            autofocus: true,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            defaultPinTheme: pin(colorScheme.outline),
            focusedPinTheme: pin(colorScheme.tertiary),
          ),
        ),
        const SizedBox(height: 16),
        _passwordField(
          context,
          controller: _passwordController,
          hint: 'New password (${E2eeLoginKdf.minPasswordLength}+ characters)',
          newPassword: true,
        ),
        const SizedBox(height: 12),
        _passwordField(
          context,
          controller: _confirmController,
          hint: 'Type the new password again',
          newPassword: true,
          onSubmit: _resetPassword,
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colorScheme.primary.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            'Your firm data is end-to-end encrypted and your old password '
            'protected your access to it. After the reset, an admin of your '
            'firm approves you again; admins use their recovery key.',
            style: textTheme.bodySmall?.copyWith(fontSize: 12, height: 1.35),
          ),
        ),
        const SizedBox(height: 14),
        _primaryButton(
          context,
          'Reset password',
          _resetPassword,
          busyLabel: 'Resetting…',
        ),
        _errorText(context),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _countdown > 0 || _resending || _busy
              ? null
              : _resendResetCode,
          child: Text(
            _countdown > 0
                ? 'Resend the code in ${_countdown}s'
                : 'Resend the code',
          ),
        ),
        TextButton(
          onPressed: _busy ? null : () => _setMode(_Mode.login),
          child: const Text('Back to log in'),
        ),
      ],
    );
  }
}

/// "End-to-end encrypted" note on the sign-in screen.
class _EncryptionBadge extends StatelessWidget {
  const _EncryptionBadge();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final green = theme.brightness == Brightness.dark
        ? const Color(0xFF4ADE80)
        : const Color(0xFF15803D);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: green.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: green.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: green.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.lock_rounded, size: 16, color: green),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'End-to-end encrypted',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: green,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  "Your firm's data is encrypted on your devices. Only your "
                  'team can read it, not even Avdok.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    height: 1.35,
                    color: scheme.onSurface.withValues(alpha: 0.72),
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

/// "By continuing you agree to the Terms and Privacy Policy" under the
/// sign-in buttons. Both stores expect the privacy policy to be reachable
/// before an account is created, not only from Settings.
class _LegalLinks extends StatelessWidget {
  const _LegalLinks();

  static const _terms = 'https://avdok.com/terms-and-conditions';
  static const _privacy = 'https://avdok.com/privacy-policy';

  Future<void> _open(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      ToastService.show('Could not open the link', type: ToastType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final muted = TextStyle(
      fontFamily: AppTextStyles.fontFamily,
      fontSize: 12,
      color: colorScheme.onSurface.withValues(alpha: 0.6),
    );
    final link = muted.copyWith(
      color: colorScheme.onSurface,
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
    );

    Widget linkText(String label, String url) => InkWell(
      onTap: () => _open(url),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text(label, style: link),
      ),
    );

    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      children: [
        Text('By continuing you agree to our', style: muted),
        linkText('Terms & Conditions', _terms),
        Text('and', style: muted),
        linkText('Privacy Policy', _privacy),
      ],
    );
  }
}
