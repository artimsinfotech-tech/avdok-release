import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../Global/functions/user_permission.dart';
import '../globals.dart';
import '../plan_access.dart';
import 'e2ee.dart';
import 'e2ee_migration.dart';
import 'e2ee_password.dart';

/// What the encryption overlay shows (see E2eeGateOverlay).
enum E2eeScreen {
  /// Nothing: the app is used normally.
  none,

  /// The account still has the starting password: choose a new one before
  /// anything else (cannot be dismissed).
  setPassword,

  /// The firm is encrypted and this device does not hold the user's keys:
  /// enter the login password.
  unlock,

  /// Keys are here; an admin has not given this user the firm key yet.
  waitingApproval,

  /// Admin whose password was reset with an email code: the new password
  /// cannot open their old keys. Recovery key, or another admin's approval.
  passwordReset,

  /// Admin: the firm must be secured (rollout on), securing is unfinished,
  /// or its recovery key has not been downloaded yet.
  secureFirm,
}

/// Where a sync meets end-to-end encryption: [check] runs at the start of
/// every sync, before anything is wiped, subscribed or downloaded.
class E2eeSession {
  E2eeSession._();

  static SupabaseClient get _supa => Supabase.instance.client;

  static final screen = ValueNotifier<E2eeScreen>(E2eeScreen.none);

  /// Whether [E2eeScreen.secureFirm] may be closed without securing (the
  /// rollout is paused and the admin opened it from Settings).
  static bool secureFirmOptional = false;

  /// Admin: opens the securing wizard by choice (Settings).
  static void openSecureFirm() {
    secureFirmOptional = true;
    screen.value = E2eeScreen.secureFirm;
  }

  /// Closes an optional securing wizard.
  static void closeSecureFirm() {
    secureFirmOptional = false;
    screen.value = E2eeScreen.none;
  }

  /// Admin: members who signed in and wait for the firm key.
  static final waitingMembers = ValueNotifier<int>(0);

  /// Admin: the waiting members themselves (for the approval pop-up).
  static final waitingList = ValueNotifier<List<E2eeMember>>(const []);

  /// A full download was stopped because the device was locked: the next
  /// sync after unlocking must be one too.
  static bool lockedDuringInitialSync = false;

  static bool get _isAdmin {
    final me = Globals.userDetails;
    return me != null && (me.admin == true || me.adminAdvocate == true);
  }

  /// Works out this device's encryption state for firm [firmId]. False when
  /// the firm's data is encrypted and the keys are not here: the sync must
  /// not download (rows would be skipped while the watermark moves past
  /// them) and the overlay asks the user for what is missing.
  static Future<bool> check(String firmId) async {
    final user = _supa.auth.currentUser;
    final uid = user?.id;
    if (uid == null) return true;

    // The starting password comes first: nothing is downloaded, and no key
    // is made, until the user has chosen their own.
    if (E2eePassword.mustChangePassword(user)) {
      screen.value = E2eeScreen.setPassword;
      return false;
    }
    if (screen.value == E2eeScreen.setPassword) screen.value = E2eeScreen.none;

    // The login password's key is on this device (typed here since the last
    // logout): make or open the user's key pair without asking. Done for
    // every firm, encrypted or not, so admins can approve members as soon
    // as the firm is secured.
    Uint8List? encKey;
    var keysNotOpened = false;
    try {
      await E2eePassword.retryPendingRewrap();
      encKey = await E2eePassword.currentEncKey();
      if (encKey != null) {
        keysNotOpened =
            await E2ee.ensureKeyPair(
              uid: uid,
              firmId: firmId,
              encKey: encKey,
            ) ==
            E2eeKeyPairOutcome.notOpened;
      }
    } catch (e) {
      debugPrint('E2eeSession: key pair: $e');
    }

    Map<String, dynamic>? firm;
    try {
      firm = await _supa
          .from('firms')
          .select('e2ee_state, e2ee_key_version, paid_upto_date, trial_ends_at')
          .eq('id', firmId)
          .maybeSingle();
    } on PostgrestException catch (e) {
      // Server not updated yet (no encryption columns): nothing to do.
      if (e.code == '42703' || e.code == 'PGRST204') {
        screen.value = E2eeScreen.none;
        return true;
      }
      rethrow;
    }
    final state = (firm?['e2ee_state'] as String?) ?? 'off';
    final version = (firm?['e2ee_key_version'] as num?)?.toInt();
    _cacheFirmState(firmId, state, version);

    // The password was reset with an email code: the new one cannot open
    // the old keys. With nothing to lose (no access yet, firm not secured)
    // or as a member (an admin approves them again), new keys are made at
    // once and the admins are told. An admin who had access chooses first:
    // the recovery key restores it without anyone's help.
    if (keysNotOpened && encKey != null) {
      final hadAccess =
          state != 'off' &&
          await E2ee.hasShare(uid: uid, firmId: firmId, version: version);
      if (hadAccess && _isAdmin) {
        screen.value = E2eeScreen.passwordReset;
        return false;
      }
      await E2ee.setupKeyPair(uid: uid, firmId: firmId, encKey: encKey);
    }

    final gate = await E2ee.prepare(
      uid: uid,
      firmId: firmId,
      currentVersion: version,
    );

    // No plan picked, trial over or plan expired: the server refuses the
    // wizard's writes, and the wizard would cover the plan / renew screen.
    // Securing waits for an active plan (see [_watchPlan]).
    // From the server, not the cached firm: a cache from before an update
    // (or not refreshed yet) can lack the plan dates and read as "no plan",
    // which kept the wizard from ever opening.
    final planBlocked = firm != null && planBlockedIn(firm);
    _watchPlan(firmId, planBlocked);
    if (planBlocked &&
        screen.value == E2eeScreen.secureFirm &&
        !secureFirmOptional) {
      screen.value = E2eeScreen.none;
    }

    if (state == 'off') {
      final mandatory = _isAdmin && !planBlocked && await _rolloutOn();
      waitingMembers.value = 0;
      if (mandatory) {
        // Secured first, then downloaded: the sync waits for the wizard,
        // which runs it again when it is done.
        secureFirmOptional = false;
        screen.value = E2eeScreen.secureFirm;
        return false;
      }
      if (screen.value != E2eeScreen.secureFirm || !secureFirmOptional) {
        // An admin securing by choice keeps the wizard open.
        screen.value = E2eeScreen.none;
      }
      return true;
    }
    if (gate == E2eeGate.ready) {
      final unfinished =
          _isAdmin &&
          !planBlocked &&
          (state == 'migrating' || await recoveryKeyPending(firmId));
      if (unfinished) {
        // An unfinished securing (or a recovery key never downloaded) is
        // finished by an admin before the download.
        secureFirmOptional = false;
        screen.value = E2eeScreen.secureFirm;
        return false;
      }
      if (screen.value != E2eeScreen.secureFirm) {
        // (An open wizard closes itself when it is done.)
        screen.value = E2eeScreen.none;
      }
      if (state == 'on' && _isAdmin) {
        unawaited(E2eeMigration.encryptLeftoverFiles());
        unawaited(E2eeMigration.encryptLeftoverRows());
      }
      await refreshWaitingMembers();
      return true;
    }
    screen.value = gate == E2eeGate.waitingApproval
        ? E2eeScreen.waitingApproval
        : E2eeScreen.unlock;
    return false;
  }

  /// Whether a `firms` row (with `paid_upto_date`, `trial_ends_at`) has no
  /// active plan: no plan picked, trial over or plan expired.
  static bool planBlockedIn(Map<String, dynamic> firm) {
    final paid = firm['paid_upto_date'];
    final trial = firm['trial_ends_at'];
    return PlanAccess.isBlockedState(
      PlanAccess.stateFor(
        paidUptoDate: paid is String ? DateTime.tryParse(paid) : null,
        trialEndsAt: trial is String ? DateTime.tryParse(trial)?.toUtc() : null,
      ),
    );
  }

  /// The firm's plan, read from the server. False when it cannot be read
  /// (the server then refuses the writes itself, with a clear message).
  static Future<bool> planBlockedOnServer(String firmId) async {
    try {
      final row = await _supa
          .from('firms')
          .select('paid_upto_date, trial_ends_at')
          .eq('id', firmId)
          .maybeSingle();
      return row != null && planBlockedIn(row);
    } catch (e) {
      debugPrint('E2eeSession: plan check: $e');
      return false;
    }
  }

  static bool get _planBlocked {
    final firm = Globals.firmDetails;
    return firm != null && PlanAccess.isBlocked(firm);
  }

  static bool _planListening = false;
  static bool _lastPlanBlocked = false;
  static String? _planFirmId;

  /// Runs [check] again once a blocked plan becomes active (trial picked,
  /// renewed), so the securing wizard opens without waiting for a restart.
  static void _watchPlan(String firmId, bool blocked) {
    _planFirmId = firmId;
    _lastPlanBlocked = blocked;
    if (_planListening) return;
    _planListening = true;
    Globals.firmDetailsListenable.addListener(() {
      final id = _planFirmId;
      if (!_lastPlanBlocked || id == null || _planBlocked) return;
      if (Globals.firmDetails?.id != id) return;
      _lastPlanBlocked = false;
      unawaited(
        check(id).catchError((Object e) {
          debugPrint('E2eeSession: check after plan change: $e');
          return true;
        }),
      );
    });
  }

  /// Waiting member: asks [approverId] to approve them (push + email to
  /// that person only). See [_askResult].
  static Future<E2eeAskResult> requestApproval(String approverId) =>
      _ask({'request': approverId});

  /// Waiting member: tells the approver they asked again.
  static Future<E2eeAskResult> resendApprovalRequest() =>
      _ask({'resend': true});

  static Future<E2eeAskResult> _ask(Map<String, dynamic> body) async {
    final res = await Supabase.instance.client.functions
        .invoke('e2ee-approval-email', body: body)
        .timeout(const Duration(seconds: 30));
    return _askResult(res.data);
  }

  static E2eeAskResult _askResult(Object? data) {
    if (data is Map && data['too_soon'] == true) {
      return E2eeAskResult.tooSoon(
        (data['retry_in_seconds'] as num?)?.toInt() ?? 60,
      );
    }
    if (data is Map && data['sent'] == true) return E2eeAskResult.sent();
    if (data is Map && data['skipped'] != null) return E2eeAskResult.nothing();
    throw StateError('Could not send the request. Please try again.');
  }

  /// Whether this user may approve logins: admins, or the Login Approval
  /// permission (Permissions tab, by designation or employee).
  static Future<bool> canApproveLogins() async {
    if (_isAdmin) return true;
    try {
      final p = await userPermission('login_approval');
      return p.managesApproval != '[]' && p.managesApproval.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Approvers: the members waiting for THIS user (they asked them; for
  /// admins also the ones who asked nobody yet), for the pop-up and banner.
  ///
  /// One lookup at a time: a call that comes in meanwhile (the push and the
  /// poll often arrive together) makes the running one look again when done,
  /// so a slow, older answer never overwrites a newer one.
  static Future<void>? _refreshing;
  static bool _refreshAgain = false;

  static Future<void> refreshWaitingMembers() {
    final running = _refreshing;
    if (running != null) {
      _refreshAgain = true;
      return running;
    }
    final done = () async {
      try {
        do {
          _refreshAgain = false;
          await _refreshWaitingOnce();
        } while (_refreshAgain);
      } finally {
        _refreshing = null;
      }
    }();
    return _refreshing = done;
  }

  static Future<void> _refreshWaitingOnce() async {
    if (E2ee.keyring == null || !await canApproveLogins()) {
      waitingMembers.value = 0;
      waitingList.value = const [];
      return;
    }
    try {
      final me = Supabase.instance.client.auth.currentUser?.id;
      final members = await E2ee.members();
      final waiting = members
          .where(
            (m) =>
                m.waiting &&
                (m.requestedApproverId == me ||
                    (_isAdmin && m.requestedApproverId == null)),
          )
          .toList();
      waitingList.value = waiting;
      waitingMembers.value = waiting.length;
    } catch (e) {
      debugPrint('E2eeSession: members: $e');
    }
  }

  static Timer? _approvalPoll;

  /// Admins and approvers: look for waiting members every few seconds while
  /// the app is open, so the approval pop-up appears without a restart (the
  /// push may be off or not delivered, e.g. on the web). Cheap: one small
  /// query, only for approvers of a secured firm on an unlocked device.
  static void watchApprovals() {
    _approvalPoll ??= Timer.periodic(const Duration(seconds: 20), (_) {
      if (E2ee.keyring != null &&
          (Globals.firmDetails?.e2eeState ?? 'off') != 'off') {
        unawaited(refreshWaitingMembers());
      }
    });
  }

  static Timer? _signalRetry;
  static int _signalTries = 0;

  /// An approval request just reached this device (push, or the live
  /// notification stream, which is usually first): look it up at once. When
  /// the keys are not open yet (app just started, or still unlocking) it
  /// tries again every few seconds, so the pop-up is not lost.
  static void onApprovalSignal() {
    _signalRetry?.cancel();
    _signalTries = 0;
    unawaited(_signalLookup());
  }

  static Future<void> _signalLookup() async {
    if (E2ee.keyring != null) {
      await refreshWaitingMembers();
      return;
    }
    if (++_signalTries > 20) return;
    _signalRetry = Timer(
      const Duration(seconds: 3),
      () => unawaited(_signalLookup()),
    );
  }

  /// A push arrived while the app is open: an approval request is looked up
  /// at once.
  static void onPushInForeground(Map<String, dynamic> data) {
    if (data['route_page'] == 'e2ee_approvals' || data.isEmpty) {
      onApprovalSignal();
    }
  }

  /// Keeps the firm cache's encryption state in step with the server (saves
  /// read it to decide whether to encrypt).
  static void _cacheFirmState(String firmId, String state, int? version) {
    final cached = Globals.firmDetails;
    if (cached == null || cached.id != firmId) return;
    if (cached.e2eeState == state && cached.e2eeKeyVersion == version) return;
    Globals.firmDetails = cached.copyWith(
      e2eeState: state,
      e2eeKeyVersion: version,
    );
  }

  static Future<bool> _rolloutOn() async {
    try {
      final row = await _supa.from('e2ee_rollout').select('mode').maybeSingle();
      return row?['mode'] == 'on';
    } catch (e) {
      debugPrint('E2eeSession: rollout: $e');
      return false;
    }
  }

  /// Marks the firm's new state locally after this device changed it.
  static void firmStateChanged(String state, int? version) {
    final firmId = Globals.firmDetails?.id;
    if (firmId != null) _cacheFirmState(firmId, state, version);
  }

  // ── Recovery key download ─────────────────────────────────────────────

  static String _recoveryPendingKey(String firmId) =>
      'e2ee.recoveryPending.$firmId';

  /// Whether this device secured firm [firmId] and its recovery key has not
  /// been downloaded yet (the wizard reopens until it is). Kept across
  /// logouts on purpose.
  static Future<bool> recoveryKeyPending(String firmId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_recoveryPendingKey(firmId)) ?? false;
  }

  static Future<void> setRecoveryKeyPending(String firmId, bool pending) async {
    final prefs = await SharedPreferences.getInstance();
    if (pending) {
      await prefs.setBool(_recoveryPendingKey(firmId), true);
    } else {
      await prefs.remove(_recoveryPendingKey(firmId));
    }
  }

  // ── Starting password ─────────────────────────────────────────────────

  static StreamSubscription<AuthState>? _authSub;

  /// Shows the "choose your password" screen whenever the signed-in account
  /// still has the starting password, also before it has a firm (no sync
  /// runs then). Call once at startup.
  static void watchStartingPassword() {
    _applyStartingPassword(_supa.auth.currentUser);
    _authSub ??= _supa.auth.onAuthStateChange.listen((state) {
      // A password reset signs in first and sets the new password right
      // after (which also clears the flag): no screen in between.
      if (state.event == AuthChangeEvent.passwordRecovery) return;
      // A sign-in from the login screen: the screen waits until the app
      // has moved on to the home page ([showStartingPasswordIfNeeded]),
      // instead of covering the login screen while it navigates behind.
      if (state.event == AuthChangeEvent.signedIn &&
          screen.value != E2eeScreen.setPassword &&
          E2eePassword.mustChangePassword(state.session?.user)) {
        return;
      }
      _applyStartingPassword(state.session?.user);
    }, onError: (Object e) => debugPrint('E2eeSession: auth: $e'));
  }

  static void _applyStartingPassword(User? user) {
    if (E2eePassword.mustChangePassword(user)) {
      screen.value = E2eeScreen.setPassword;
    } else if (screen.value == E2eeScreen.setPassword) {
      screen.value = E2eeScreen.none;
    }
  }

  /// The login screen calls this once the page after it is showing: the
  /// "choose your password" screen appears now, over that page.
  static void showStartingPasswordIfNeeded() =>
      _applyStartingPassword(_supa.auth.currentUser);

  /// Logout: forget keys and screens.
  static Future<void> signOut() async {
    screen.value = E2eeScreen.none;
    waitingMembers.value = 0;
    waitingList.value = const [];
    lockedDuringInitialSync = false;
    await E2ee.forgetDevice();
  }
}

/// The outcome of asking an approver (or asking again).
class E2eeAskResult {
  E2eeAskResult._(this.sent, this.retryInSeconds, this.nothingWaits);
  E2eeAskResult.sent() : this._(true, 0, false);
  E2eeAskResult.tooSoon(int seconds) : this._(false, seconds, false);
  E2eeAskResult.nothing() : this._(false, 0, true);

  final bool sent;

  /// The same approver was told a moment ago: wait this long.
  final int retryInSeconds;

  /// Nothing waits any more (approved meanwhile) or nothing to resend.
  final bool nothingWaits;
}
