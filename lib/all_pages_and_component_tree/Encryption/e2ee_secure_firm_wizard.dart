import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../database/sync_to_drift_and_subscribe.dart';
import '../../services/globals.dart';
import '../../services/e2ee/e2ee.dart';
import '../../services/e2ee/e2ee_migration.dart';
import '../../services/e2ee/e2ee_password.dart';
import '../../services/e2ee/e2ee_session.dart';
import 'e2ee_ui.dart';

/// Admin wizard that secures the firm (docs/e2ee/DESIGN.md §7): the admin's
/// keys (from the login password, no extra input), the firm key, every
/// existing row encrypted on the server, then the recovery key, which must
/// be downloaded before the app continues (and the first download runs).
///
/// Starts by itself when securing is required; resumable: each step is
/// worked out from the server's state, so closing the app midway and
/// opening it again continues where it stopped.
class E2eeSecureFirmWizard extends StatefulWidget {
  const E2eeSecureFirmWizard({super.key, required this.onLogout});

  final Future<void> Function() onLogout;

  @override
  State<E2eeSecureFirmWizard> createState() => _E2eeSecureFirmWizardState();
}

enum _Step { intro, working, password, recoveryKey, otherAdmin }

class _E2eeSecureFirmWizardState extends State<E2eeSecureFirmWizard> {
  final _pass = TextEditingController();

  var _step = _Step.intro;
  bool _busy = false;
  String? _error;
  String _status = 'Getting ready…';
  String? _recoveryKey;
  bool _recoverySaved = false;
  int _done = 0;
  int _total = 0;

  SupabaseClient get _supa => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    // Required securing starts at once; opened by choice from Settings, the
    // admin confirms first.
    if (!E2eeSession.secureFirmOptional) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _start());
    }
  }

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  Future<({String state, int? version})> _firmState() async {
    final ids = e2eeIds();
    final row = await _supa
        .from('firms')
        .select('e2ee_state, e2ee_key_version')
        .eq('id', ids.firmId)
        .single();
    final state = row['e2ee_state'] as String? ?? 'off';
    final version = (row['e2ee_key_version'] as num?)?.toInt();
    E2eeSession.firmStateChanged(state, version);
    return (state: state, version: version);
  }

  void _go(_Step step) {
    if (!mounted) return;
    setState(() {
      _step = step;
      _error = null;
    });
  }

  void _say(String status) {
    if (mounted) setState(() => _status = status);
  }

  /// Works out and runs every step from the server's state.
  Future<void> _start() async {
    if (_busy) return;
    _go(_Step.working);
    setState(() => _busy = true);
    try {
      await _run();
    } catch (e) {
      if (mounted) setState(() => _error = e2eeErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run() async {
    final ids = e2eeIds();
    _say('Preparing your keys…');
    var status = await E2ee.keyPairStatus(uid: ids.uid, firmId: ids.firmId);
    if (status != E2eeKeyPairStatus.unlocked) {
      final encKey = await E2eePassword.currentEncKey();
      if (encKey != null) {
        await E2ee.ensureKeyPair(
          uid: ids.uid,
          firmId: ids.firmId,
          encKey: encKey,
        );
        status = await E2ee.keyPairStatus(uid: ids.uid, firmId: ids.firmId);
      }
      if (status != E2eeKeyPairStatus.unlocked) return _go(_Step.password);
    }

    // The server refuses every write of a firm without an active plan: don't
    // start (and leave the firm half-way) until it is renewed.
    if (await E2eeSession.planBlockedOnServer(ids.firmId)) {
      throw StateError(
        'Your plan is not active. Renew or choose a plan in Settings › '
        'Subscription, then secure your data.',
      );
    }

    var firm = await _firmState();
    if (firm.version == null) {
      _say('Creating your firm key…');
      final recovery = await E2ee.createFirmKey(
        uid: ids.uid,
        firmId: ids.firmId,
        currentVersion: null,
      );
      if (recovery != null) _recoveryKey = recovery;
      firm = await _firmState();
    }
    final gate = await E2ee.prepare(
      uid: ids.uid,
      firmId: ids.firmId,
      currentVersion: firm.version,
    );
    if (gate != E2eeGate.ready) return _go(_Step.otherAdmin);

    // From here the recovery key must reach the admin, even if the app
    // closes before it is shown (the wizard reopens until it is saved).
    await E2eeSession.setRecoveryKeyPending(ids.firmId, true);

    if (firm.state != 'on') {
      if (firm.state == 'off') {
        await _supa.rpc('e2ee_set_state', params: {'p_state': 'migrating'});
        E2eeSession.firmStateChanged('migrating', firm.version);
      }
      _say('Encrypting your data…');
      await E2eeMigration.run(
        onProgress: (done, total) {
          if (mounted) {
            setState(() {
              _done = done;
              _total = total;
            });
          }
        },
      );
      E2eeSession.firmStateChanged('on', firm.version);
    }

    // A key from an earlier, interrupted run was never shown: make a fresh
    // one (the old one stops working).
    _recoveryKey ??= await E2ee.newRecoveryKey(
      uid: ids.uid,
      firmId: ids.firmId,
      currentVersion: firm.version ?? 1,
    );
    _go(_Step.recoveryKey);
  }

  Future<void> _submitPassword() async {
    if (_pass.text.isEmpty) {
      setState(() => _error = 'Enter your password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ids = e2eeIds();
      final encKey = await E2eePassword.verify(_pass.text);
      final status = await E2ee.keyPairStatus(uid: ids.uid, firmId: ids.firmId);
      if (status == E2eeKeyPairStatus.missing) {
        await E2ee.setupKeyPair(
          uid: ids.uid,
          firmId: ids.firmId,
          encKey: encKey,
        );
      } else {
        await E2ee.unlockWithKey(
          uid: ids.uid,
          firmId: ids.firmId,
          encKey: encKey,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e is E2eeWrongPassword
              ? 'That password is not correct.'
              : e2eeErrorText(e);
        });
      }
      return;
    }
    if (mounted) setState(() => _busy = false);
    await _start();
  }

  Future<void> _finish() async {
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (firmId != null) {
      await E2eeSession.setRecoveryKeyPending(firmId, false);
    }
    E2eeSession.closeSecureFirm();
    // The download that waited for securing (a full one after sign-in), and
    // members' screens pick up the new state.
    await SyncToDriftAndSubscribe.resumeAfterUnlock();
  }

  @override
  Widget build(BuildContext context) {
    return switch (_step) {
      _Step.intro => E2eeCard(
        icon: Icons.shield_rounded,
        title: 'Secure your firm data',
        message:
            "Avdok encrypts your firm's cases, hearings, tasks, invoices, "
            'expenses, approvals and files end to end. Only your team can '
            'read them, not even Avdok.\n\nYour data is encrypted now (keep '
            'the app open), then you download your recovery key.',
        children: [
          E2eeError(_error),
          E2eeButton(label: 'Secure now', busy: _busy, onPressed: _start),
          if (E2eeSession.secureFirmOptional)
            E2eeButton(
              label: 'Not now',
              secondary: true,
              onPressed: _busy ? null : E2eeSession.closeSecureFirm,
            ),
        ],
      ),
      _Step.working => E2eeCard(
        icon: Icons.enhanced_encryption_rounded,
        title: 'Encrypting your firm data',
        message:
            'Your data is being end-to-end encrypted. Keep the app open; '
            'this takes a moment.',
        children: [
          if (_error == null) ...[
            LinearProgressIndicator(
              value: _total == 0 ? null : (_done / _total).clamp(0.0, 1.0),
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 10),
            Text(
              _total == 0 ? _status : '$_done of $_total records',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
          ],
          E2eeError(_error),
          if (_error != null)
            E2eeButton(label: 'Try again', busy: _busy, onPressed: _start),
          if (_error != null) _LogoutLink(widget.onLogout),
        ],
      ),
      _Step.password => E2eeCard(
        icon: Icons.lock_rounded,
        title: 'Enter your password',
        message:
            'Your password protects the encryption keys. Enter it once on '
            'this device to continue.',
        children: [
          E2eePasswordField(
            controller: _pass,
            label: 'Your Avdok password',
            autofocus: true,
            enabled: !_busy,
            onSubmitted: (_) => _submitPassword(),
          ),
          E2eeError(_error),
          E2eeButton(
            label: 'Continue',
            busy: _busy,
            onPressed: _submitPassword,
          ),
          _LogoutLink(widget.onLogout),
        ],
      ),
      _Step.recoveryKey => E2eeCard(
        icon: Icons.verified_user_rounded,
        title: 'Your firm data is encrypted',
        message:
            'Download your recovery key and keep it somewhere safe. If every '
            "admin loses access, it is the only way back into your firm's "
            'data. Avdok cannot see or recover it.',
        children: [
          E2eeRecoveryKeyPanel(
            recoveryKey: _recoveryKey ?? '',
            onSaved: () => setState(() => _recoverySaved = true),
          ),
          E2eeButton(
            label: _recoverySaved ? 'Continue' : 'Download to continue',
            onPressed: _recoverySaved ? _finish : null,
          ),
        ],
      ),
      _Step.otherAdmin => E2eeCard(
        icon: Icons.group_rounded,
        title: 'Another admin is securing the firm',
        message:
            'Another admin of your firm has already created the encryption '
            'key. Ask them to approve you in Settings → Account.',
        children: [
          E2eeButton(
            label: 'OK',
            onPressed: () {
              E2eeSession.closeSecureFirm();
              SyncToDriftAndSubscribe.syncAll();
            },
          ),
        ],
      ),
    };
  }
}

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
