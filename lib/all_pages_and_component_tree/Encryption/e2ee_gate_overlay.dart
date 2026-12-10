import 'dart:async';
import 'dart:typed_data';
import 'dart:ui';

import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../Global/Components/unlock_by_pin.dart';
import '../../Global/toast/toast_service.dart';
import '../../database/sync_to_drift_and_subscribe.dart';
import '../../services/e2ee/e2ee.dart';
import '../../services/e2ee/e2ee_password.dart';
import '../../services/e2ee/e2ee_session.dart';
import '../../services/globals.dart';
import 'e2ee_secure_firm_wizard.dart';
import '../../Global/Components/adaptive_profile_avatar.dart';
import 'e2ee_account_sections.dart';
import 'e2ee_ui.dart';

/// Shows the account and encryption screens over the whole app (choosing a
/// password, unlocking, waiting for approval, securing the firm; see
/// [E2eeSession.screen]), and a banner for admins when members wait for
/// approval. Wraps the root Navigator: the screens carry their own Overlay
/// so text fields work here.
class E2eeGateOverlay extends StatefulWidget {
  const E2eeGateOverlay({
    super.key,
    required this.child,
    required this.onLogout,
  });

  final Widget child;
  final Future<void> Function() onLogout;

  @override
  State<E2eeGateOverlay> createState() => _E2eeGateOverlayState();
}

class _E2eeGateOverlayState extends State<E2eeGateOverlay> {
  /// Requests already announced by the pop-up in this session ([_key]).
  final _announced = <String>{};
  List<E2eeMember> _pending = const [];
  Timer? _retry;
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    E2eeSession.waitingList.addListener(_onWaiting);
    E2eeSession.screen.addListener(_maybeShow);
    E2eeAccountActions.approvalDialogs.addListener(_onDialogsChanged);
  }

  // An approve dialog closed: show what came in meanwhile. Deferred, as the
  // count also changes while a route is being torn down.
  void _onDialogsChanged() {
    if (E2eeAccountActions.approvalDialogs.value == 0) {
      scheduleMicrotask(_maybeShow);
    }
  }

  @override
  void dispose() {
    E2eeSession.waitingList.removeListener(_onWaiting);
    E2eeSession.screen.removeListener(_maybeShow);
    E2eeAccountActions.approvalDialogs.removeListener(_onDialogsChanged);
    _retry?.cancel();
    super.dispose();
  }

  /// One key per request: a member who asks again (a resend) is announced
  /// again.
  String _key(E2eeMember m) =>
      '${m.userId}|${m.requestedAt?.toIso8601String()}';

  void _onWaiting() {
    final waiting = E2eeSession.waitingList.value;
    // Forget requests that are over (approved, or gone), so the set stays
    // small and a new request opens the pop-up again.
    _announced.retainAll(waiting.map(_key));
    final fresh = [
      for (final m in waiting)
        if (!_announced.contains(_key(m))) m,
    ];
    if (fresh.isEmpty) return;
    // On Settings → Account the member shows in MEMBER APPROVALS at once:
    // no pop-up on top of it.
    if (E2eeAccountActions.sectionsOnScreen > 0) {
      _announced.addAll(fresh.map(_key));
      return;
    }
    _pending = fresh;
    _maybeShow();
  }

  /// Shows the pop-up once nothing covers the app: never over (or under)
  /// the PIN lock, where it would also take the keyboard from the PIN
  /// field, nor over an encryption screen, nor while the user is typing
  /// their password in an approve dialog. Retried until then (and at once
  /// when such a dialog closes).
  void _maybeShow() {
    if (_pending.isEmpty || _showing || !mounted) return;
    // The user opened Settings → Account meanwhile: they see the requests in
    // MEMBER APPROVALS, so there is nothing left to announce.
    if (E2eeAccountActions.sectionsOnScreen > 0) {
      _announced.addAll(_pending.map(_key));
      _pending = const [];
      return;
    }
    final nav = ToastService.navigatorKey.currentState;
    final blocked =
        UnlockByPin.isLocked ||
        E2eeSession.screen.value != E2eeScreen.none ||
        E2eeAccountActions.busyWithApprovals ||
        nav == null;
    if (blocked) {
      _retry?.cancel();
      _retry = Timer(const Duration(seconds: 2), _maybeShow);
      return;
    }
    // Only those still waiting (one may have been approved meanwhile).
    final stillWaiting = E2eeSession.waitingList.value.map(_key).toSet();
    final members = [
      for (final m in _pending)
        if (stillWaiting.contains(_key(m))) m,
    ];
    _pending = const [];
    if (members.isEmpty) return;
    _announced.addAll(members.map(_key));
    _showing = true;
    showDialog<void>(
      context: nav.context,
      builder: (context) => _ApprovalPopup(members: members),
    ).whenComplete(() {
      _showing = false;
      _maybeShow();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<E2eeScreen>(
      valueListenable: E2eeSession.screen,
      builder: (context, screen, _) {
        return Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            if (screen == E2eeScreen.none) const _WaitingMembersBanner(),
            if (screen != E2eeScreen.none)
              Positioned.fill(
                child: _GateLayer(
                  key: ValueKey(screen),
                  screen: screen,
                  onLogout: widget.onLogout,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// "X asked you to approve them" (admins and approvers, app open).
class _ApprovalPopup extends StatelessWidget {
  const _ApprovalPopup({required this.members});

  final List<E2eeMember> members;

  static const _maxRows = 3;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final many = members.length > 1;
    return E2eeDialogFrame(
      icon: Icons.verified_user_rounded,
      title: 'Approval needed',
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            many
                ? '${members.length} team members asked you to approve their '
                      'sign-in to your firm\'s encrypted data.'
                : 'A team member asked you to approve their sign-in to your '
                      'firm\'s encrypted data.',
            style: GoogleFonts.poppins(
              fontSize: 13,
              color: scheme.onSurface.withValues(alpha: 0.65),
            ),
          ),
          const SizedBox(height: 14),
          for (final m in members.take(_maxRows)) _PersonRow(member: m),
          if (members.length > _maxRows)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '+ ${members.length - _maxRows} more',
                style: GoogleFonts.poppins(
                  fontSize: 12,
                  color: scheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ),
          const SizedBox(height: 12),
          Text(
            'Review and approve with your login password.',
            style: GoogleFonts.poppins(
              fontSize: 12,
              color: scheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Later'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(context);
            E2eeAccountActions.openPendingApprovals();
          },
          child: const Text('Review now'),
        ),
      ],
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.member});

  final E2eeMember member;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = member.name ?? member.email ?? 'A team member';
    final detail = member.name != null ? member.email : null;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outline.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          AdaptiveProfileAvatar(
            imageUrl: member.userImage,
            name: name,
            radius: 18,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (detail != null || member.designationName != null)
                  Text(
                    [
                      if (member.designationName != null)
                        member.designationName!,
                      ?detail,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.poppins(
                      fontSize: 11.5,
                      color: scheme.onSurface.withValues(alpha: 0.55),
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

class _GateLayer extends StatefulWidget {
  const _GateLayer({super.key, required this.screen, required this.onLogout});

  final E2eeScreen screen;
  final Future<void> Function() onLogout;

  @override
  State<_GateLayer> createState() => _GateLayerState();
}

class _GateLayerState extends State<_GateLayer> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (_) => _page(),
    opaque: true,
  );

  Widget _page() {
    return switch (widget.screen) {
      E2eeScreen.setPassword => _SetPasswordPage(onLogout: widget.onLogout),
      E2eeScreen.unlock => _UnlockPage(onLogout: widget.onLogout),
      E2eeScreen.passwordReset => _PasswordResetPage(onLogout: widget.onLogout),
      E2eeScreen.waitingApproval => _WaitingPage(onLogout: widget.onLogout),
      E2eeScreen.secureFirm => E2eeSecureFirmWizard(onLogout: widget.onLogout),
      E2eeScreen.none => const SizedBox.shrink(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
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
            child: ScaffoldMessenger(child: Overlay(initialEntries: [_entry])),
          ),
        ],
      ),
    );
  }
}

/// Re-runs the sync that stopped because this device was locked (or the
/// password had to be chosen first).
Future<void> _continue() async {
  if (Globals.firmDetails?.id == null && Globals.userDetails?.firmId == null) {
    return;
  }
  await SyncToDriftAndSubscribe.resumeAfterUnlock();
}

/// A "Log out" text button under the forms.
class _LogoutLink extends StatelessWidget {
  const _LogoutLink(this.onLogout);

  final Future<void> Function() onLogout;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      icon: const Icon(Icons.logout_rounded, size: 18),
      label: const Text('Log out'),
      onPressed: onLogout,
    );
  }
}

String _wrongPassword(Object e) =>
    e is E2eeWrongPassword ? 'That password is not correct.' : e2eeErrorText(e);

// ── Choose your password (first sign-in) ────────────────────────────────

class _SetPasswordPage extends StatefulWidget {
  const _SetPasswordPage({required this.onLogout});

  final Future<void> Function() onLogout;

  @override
  State<_SetPasswordPage> createState() => _SetPasswordPageState();
}

class _SetPasswordPageState extends State<_SetPasswordPage> {
  final _pass = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pass.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final error = e2eeNewPasswordError(_pass.text, _confirm.text);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await E2eePassword.setNewPassword(_pass.text);
      ToastService.show('Your password is set');
      E2eeSession.screen.value = E2eeScreen.none;
      await _continue();
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = e2eeErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    String? email;
    try {
      email = Supabase.instance.client.auth.currentUser?.email;
    } catch (_) {
      email = null; // (not initialised: widget tests)
    }
    return E2eeCard(
      icon: Icons.password_rounded,
      title: 'Choose your password',
      message:
          'Your account has a starting password. Choose your own to continue'
          '${email == null ? '' : ' as $email'}. It also protects your firm '
          "data, which is end-to-end encrypted: keep it private.",
      children: [
        E2eePasswordField(
          controller: _pass,
          label: 'New password',
          autofocus: true,
          enabled: !_busy,
        ),
        E2eePasswordField(
          controller: _confirm,
          label: 'Type it again',
          enabled: !_busy,
          onSubmitted: (_) => _submit(),
        ),
        E2eeError(_error),
        E2eeButton(label: 'Set password', busy: _busy, onPressed: _submit),
        const SizedBox(height: 8),
        _LogoutLink(widget.onLogout),
      ],
    );
  }
}

// ── Unlock with the login password ──────────────────────────────────────

class _UnlockPage extends StatefulWidget {
  const _UnlockPage({required this.onLogout});

  final Future<void> Function() onLogout;

  @override
  State<_UnlockPage> createState() => _UnlockPageState();
}

class _UnlockPageState extends State<_UnlockPage> {
  final _pass = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  /// Checks the password, keeps its key here, and runs the sync again: the
  /// encryption check opens (or, after a password reset, renews) the keys.
  Future<void> _unlock() async {
    if (_pass.text.isEmpty) {
      setState(() => _error = 'Enter your password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await E2eePassword.verify(_pass.text);
      await _continue();
    } catch (e) {
      if (mounted) setState(() => _error = _wrongPassword(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return E2eeCard(
      icon: Icons.lock_rounded,
      title: 'Unlock your firm data',
      message:
          "Your firm's data is end-to-end encrypted. Enter your Avdok "
          'password to open it on this device.',
      children: [
        E2eePasswordField(
          controller: _pass,
          label: 'Your Avdok password',
          autofocus: true,
          enabled: !_busy,
          onSubmitted: (_) => _unlock(),
        ),
        E2eeError(_error),
        E2eeButton(label: 'Unlock', busy: _busy, onPressed: _unlock),
        const SizedBox(height: 8),
        Text(
          'Forgot your password? Log out and use "Forgot password?" on the '
          'sign-in screen.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        _LogoutLink(widget.onLogout),
      ],
    );
  }
}

// ── Admin after a password reset ────────────────────────────────────────

class _PasswordResetPage extends StatefulWidget {
  const _PasswordResetPage({required this.onLogout});

  final Future<void> Function() onLogout;

  @override
  State<_PasswordResetPage> createState() => _PasswordResetPageState();
}

class _PasswordResetPageState extends State<_PasswordResetPage> {
  final _recovery = TextEditingController();
  bool _busy = false;
  String? _error;

  /// Other admins who can approve this one (null while loading).
  int? _otherAdmins;

  @override
  void initState() {
    super.initState();
    _loadAdmins();
  }

  @override
  void dispose() {
    _recovery.dispose();
    super.dispose();
  }

  Future<void> _loadAdmins() async {
    try {
      final me = e2eeIds().uid;
      final members = await E2ee.members();
      final n = members
          .where((m) => m.isAdmin && m.hasCurrentKey && m.userId != me)
          .length;
      if (mounted) setState(() => _otherAdmins = n);
    } catch (e) {
      debugPrint('E2ee: admins: $e');
      if (mounted) setState(() => _otherAdmins = 0);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      await _continue();
    } on E2eeWrongRecoveryKey {
      if (mounted) {
        setState(() => _error = 'That recovery key is not correct.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = e2eeErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Uint8List> _encKey() async {
    final key = await E2eePassword.currentEncKey();
    if (key == null) throw StateError('Please sign in again.');
    return key;
  }

  void _recover() {
    final text = e2eeRecoveryKeyFromText(_recovery.text) ?? _recovery.text;
    if (text.trim().isEmpty) {
      setState(() => _error = 'Enter or choose your recovery key.');
      return;
    }
    _run(() async {
      final ids = e2eeIds();
      await E2ee.recover(
        uid: ids.uid,
        firmId: ids.firmId,
        recoveryKeyText: text,
        encKey: await _encKey(),
      );
      ToastService.show('Access restored');
    });
  }

  Future<void> _pickFile() async {
    try {
      final key = await e2eePickRecoveryKeyFile();
      if (key == null) return;
      setState(() {
        _recovery.text = key;
        _error = null;
      });
      _recover();
    } catch (e) {
      setState(() => _error = e2eeErrorText(e));
    }
  }

  void _askAdmin() => _run(() async {
    final ids = e2eeIds();
    await E2ee.setupKeyPair(
      uid: ids.uid,
      firmId: ids.firmId,
      encKey: await _encKey(),
    );
  });

  @override
  Widget build(BuildContext context) {
    final others = _otherAdmins;
    return E2eeCard(
      icon: Icons.vpn_key_rounded,
      title: 'Restore access to your firm data',
      message:
          'Your password was reset, and your firm data is end-to-end '
          'encrypted: the new password cannot open it yet. Use the recovery '
          'key you downloaded when the firm was secured '
          '(Avdok-recovery-key.txt).',
      children: [
        E2eeButton(
          label: 'Choose the recovery key file',
          busy: _busy,
          onPressed: _pickFile,
        ),
        const SizedBox(height: 8),
        E2eeTextField(
          controller: _recovery,
          label: 'Or type the recovery key',
          icon: Icons.vpn_key_rounded,
          enabled: !_busy,
          onSubmitted: (_) => _recover(),
        ),
        E2eeButton(
          label: 'Restore with this key',
          secondary: true,
          busy: _busy,
          onPressed: _recover,
        ),
        E2eeError(_error),
        if (others != null && others > 0) ...[
          const Divider(height: 28),
          Text(
            'No recovery key? Another admin of your firm can approve you '
            '(they get a notification and an email).',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          E2eeButton(
            label: 'Ask another admin to approve me',
            secondary: true,
            busy: _busy,
            onPressed: _askAdmin,
          ),
        ] else if (others == 0) ...[
          const SizedBox(height: 8),
          Text(
            'You are the only admin, so only the recovery key can open the '
            "firm's data. Without it, no one can, not even Avdok.",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ],
        const SizedBox(height: 8),
        _LogoutLink(widget.onLogout),
      ],
    );
  }
}

// ── Waiting for approval ────────────────────────────────────────────────

class _WaitingPage extends StatefulWidget {
  const _WaitingPage({required this.onLogout});

  final Future<void> Function() onLogout;

  @override
  State<_WaitingPage> createState() => _WaitingPageState();
}

/// Where the waiting screen reads whom the member may ask and whom they
/// asked (swapped in widget tests).
@visibleForTesting
Future<List<E2eeApprover>> Function() e2eeLoadApprovers = E2ee.myApprovers;
@visibleForTesting
Future<E2eeApprovalRequest?> Function() e2eeLoadApprovalRequest =
    E2ee.myApprovalRequest;

class _WaitingPageState extends State<_WaitingPage> {
  List<E2eeApprover>? _approvers;
  E2eeApprovalRequest? _request;
  String? _selected;
  String? _loadError;
  bool _choosing = false;
  bool _busy = false;
  bool _sending = false;
  // The same approver may be told again at this time (the server allows
  // once every few minutes).
  DateTime? _resendAfter;
  Timer? _poll;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    // An approver may approve any moment: look again now and then.
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => _check());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final results = await Future.wait([
        e2eeLoadApprovers(),
        e2eeLoadApprovalRequest(),
      ]);
      if (!mounted) return;
      final approvers = results[0] as List<E2eeApprover>;
      final request = results[1] as E2eeApprovalRequest?;
      setState(() {
        _approvers = approvers;
        _request = request;
        _selected ??=
            request?.approverId ??
            (approvers.length == 1 ? approvers.first.userId : null);
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => _loadError =
              'Could not load who can approve you. Check your connection.',
        );
      }
    }
  }

  Future<void> _check() async {
    if (_busy) return;
    if (mounted) setState(() => _busy = true);
    try {
      await _continue();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  int get _waitSeconds {
    final after = _resendAfter;
    if (after == null) return 0;
    final s = after.difference(DateTime.now()).inSeconds;
    return s > 0 ? s : 0;
  }

  void _blockResendFor(int seconds) {
    _resendAfter = DateTime.now().add(Duration(seconds: seconds));
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() {});
      if (_waitSeconds == 0) t.cancel();
    });
  }

  /// Sends to the selected approver ([resend]: the one asked before).
  Future<void> _send({bool resend = false}) async {
    final target = _selected;
    if (_sending || (!resend && target == null)) return;
    setState(() => _sending = true);
    try {
      final r = resend
          ? await E2eeSession.resendApprovalRequest()
          : await E2eeSession.requestApproval(target!);
      if (r.nothingWaits) {
        await _check();
        return;
      }
      final name = _nameOf(resend ? _request?.approverId : target);
      if (r.sent) {
        ToastService.show('Request sent to $name');
        _blockResendFor(5 * 60);
      } else {
        ToastService.show('Already sent to $name a moment ago');
        _blockResendFor(r.retryInSeconds);
      }
      if (mounted) setState(() => _choosing = false);
      await _load();
    } catch (e) {
      ToastService.show(
        'Could not send the request. Check your connection and try again.',
        type: ToastType.error,
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _nameOf(String? userId) {
    for (final a in _approvers ?? const <E2eeApprover>[]) {
      if (a.userId == userId) return a.label;
    }
    return _request?.approverName ?? 'your approver';
  }

  E2eeApprover? _approverById(String? id) {
    for (final a in _approvers ?? const <E2eeApprover>[]) {
      if (a.userId == id) return a;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final approvers = _approvers;
    final request = _request;
    final showPicker = request == null || _choosing;

    final children = <Widget>[];
    if (approvers == null && _loadError == null) {
      children.add(
        const Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    } else if (_loadError != null) {
      children.addAll([
        E2eeError(_loadError),
        E2eeButton(label: 'Try again', onPressed: _load),
      ]);
    } else if (showPicker) {
      children.addAll(_picker(context, approvers!));
    } else {
      children.addAll(_sent(context, request));
    }
    children.addAll([const SizedBox(height: 8), _LogoutLink(widget.onLogout)]);

    return E2eeCard(
      icon: Icons.hourglass_top_rounded,
      title: 'Waiting for approval',
      message: showPicker
          ? "Your firm's data is end-to-end encrypted. Choose who should "
                'approve you: they get a notification and an email.'
          : "Your firm's data is end-to-end encrypted. This screen opens "
                'your firm by itself once you are approved.',
      children: children,
    );
  }

  List<Widget> _picker(BuildContext context, List<E2eeApprover> approvers) {
    final scheme = Theme.of(context).colorScheme;
    if (approvers.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            'No one can approve you yet. Ask an admin of your firm to sign '
            'in to Avdok, then check again.',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurface.withValues(alpha: 0.7)),
          ),
        ),
        E2eeButton(
          label: 'Check again',
          busy: _busy,
          onPressed: () async {
            await _load();
            await _check();
          },
        ),
      ];
    }
    return [
      Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: RadioGroup<String>(
          groupValue: _selected,
          onChanged: (v) {
            if (_sending || v == null) return;
            setState(() => _selected = v);
          },
          child: Column(
            children: [
              for (var i = 0; i < approvers.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    color: scheme.outline.withValues(alpha: 0.5),
                  ),
                RadioListTile<String>(
                  value: approvers[i].userId,
                  controlAffinity: ListTileControlAffinity.trailing,
                  secondary: AdaptiveProfileAvatar(
                    imageUrl: approvers[i].userImage,
                    name: approvers[i].label,
                    radius: 18,
                  ),
                  title: Text(
                    approvers[i].label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    approvers[i].isAdmin
                        ? 'Admin'
                        : (approvers[i].designationName ?? 'Approver'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      E2eeButton(
        label: 'Send request',
        busy: _sending,
        onPressed: _selected == null ? null : () => _send(),
      ),
      if (_request != null) ...[
        const SizedBox(height: 4),
        TextButton(
          onPressed: _sending ? null : () => setState(() => _choosing = false),
          child: const Text('Cancel'),
        ),
      ],
    ];
  }

  List<Widget> _sent(BuildContext context, E2eeApprovalRequest request) {
    final scheme = Theme.of(context).colorScheme;
    final approver = _approverById(request.approverId);
    final name = approver?.label ?? request.approverName ?? 'your approver';
    final role = approver == null
        ? null
        : approver.isAdmin
        ? 'Admin'
        : approver.designationName;
    final wait = _waitSeconds;
    final waitText = wait >= 60 ? '${(wait / 60).ceil()} min' : '${wait}s';
    return [
      Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            AdaptiveProfileAvatar(
              imageUrl: approver?.userImage,
              name: name,
              radius: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Request sent to $name',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (role != null && role.isNotEmpty) role,
                      'Sent ${DateFormat('d MMM, h:mm a').format(request.requestedAt)}',
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.schedule_rounded, color: scheme.primary, size: 20),
          ],
        ),
      ),
      E2eeButton(label: 'Check again', busy: _busy, onPressed: _check),
      const SizedBox(height: 8),
      E2eeButton(
        label: wait > 0 ? 'Resend request ($waitText)' : 'Resend request',
        secondary: true,
        busy: _sending,
        onPressed: wait > 0 ? null : () => _send(resend: true),
      ),
      const SizedBox(height: 4),
      TextButton(
        onPressed: _sending
            ? null
            : () => setState(() {
                _choosing = true;
                _selected = null;
              }),
        child: const Text('Send to someone else'),
      ),
    ];
  }
}

// ── Admin banner ────────────────────────────────────────────────────────

class _WaitingMembersBanner extends StatelessWidget {
  const _WaitingMembersBanner();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: E2eeSession.waitingMembers,
      builder: (context, n, _) {
        if (n == 0) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Positioned(
          left: 0,
          right: 0,
          bottom: 24,
          child: SafeArea(
            child: Center(
              child: Material(
                color: scheme.inverseSurface,
                elevation: 8,
                borderRadius: BorderRadius.circular(28),
                child: InkWell(
                  borderRadius: BorderRadius.circular(28),
                  onTap: E2eeAccountActions.openPendingApprovals,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.verified_user_rounded,
                          size: 18,
                          color: scheme.onInverseSurface,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          n == 1
                              ? '1 member is waiting for encryption approval'
                              : '$n members are waiting for encryption approval',
                          style: TextStyle(color: scheme.onInverseSurface),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Review',
                          style: TextStyle(
                            color: scheme.onInverseSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
