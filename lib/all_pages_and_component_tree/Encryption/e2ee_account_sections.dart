import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../Global/Components/adaptive_profile_avatar.dart';
import 'package:material_ui/material_ui.dart';

import '../../Global/toast/toast_service.dart';
import '../../Global/widgets/custom_textfield.dart';
import '../../services/e2ee/e2ee.dart';
import '../../services/e2ee/e2ee_password.dart';
import '../../services/e2ee/e2ee_session.dart';
import '../../services/globals.dart';
import '../../services/member_pause.dart';
import 'e2ee_ui.dart';

/// Settings → Account: the login password, account recovery (encryption
/// status, the admin's recovery key) and member approvals.
///
/// Used by the desktop Account tab and the phone Settings page; approval
/// notifications open the approve dialog directly
/// ([E2eeAccountActions.openPendingApprovals]). Rows, groups and dialogs
/// follow the Settings look (same header, group and item style).

bool get _isAdmin {
  final me = Globals.userDetails;
  return me?.admin == true || me?.adminAdvocate == true;
}

/// The actions behind the Account rows.
class E2eeAccountActions {
  E2eeAccountActions._();

  /// Change password: current password, then the new one twice.
  static Future<void> changePassword(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => const _ChangePasswordDialog(),
  );

  /// Create a new recovery key (admins). The admin's login password is
  /// checked first: the key is made only after it is correct, then it must
  /// be downloaded before the dialog closes.
  static Future<void> newRecoveryKey(BuildContext context) async {
    final key = await showDialog<String>(
      context: context,
      builder: (_) => const _NewRecoveryKeyDialog(),
    );
    if (key == null || !context.mounted) return;
    await _showNewKey(context, key);
  }

  static Future<void> _showNewKey(BuildContext context, String key) async {
    var saved = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => PopScope(
          canPop: false,
          child: _AccountDialog(
            icon: Icons.vpn_key_rounded,
            title: 'Your New Recovery Key',
            subtitle:
                'Download it and keep it somewhere safe. It is shown only '
                'now. If you forget your password, this key gets you back '
                "into your firm's data.",
            actionLabel: saved ? 'Done' : 'Download to continue',
            onAction: saved ? () async => Navigator.pop(context) : null,
            showCancel: false,
            children: [
              E2eeRecoveryKeyPanel(
                recoveryKey: key,
                onSaved: () => setDialog(() => saved = true),
              ),
            ],
          ),
        ),
      ),
    );
    ToastService.show('New recovery key created');
  }

  /// Approve [m]: the admin confirms with their own login password, then
  /// [m] gets the firm keys. True when approved.
  static Future<bool> approve(BuildContext context, E2eeMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _ApproveMemberDialog(member: m),
    );
    if (ok != true) return false;
    ToastService.show('${m.name ?? 'Member'} approved');
    await E2eeSession.refreshWaitingMembers();
    return true;
  }

  /// Opened by an approval notification or the "Approval needed" pop-up:
  /// straight to the approve dialog for the member waiting (a short list
  /// first when several wait). Waits for the app to be ready (keys open,
  /// no encryption screen up) when it was just started by the tap.
  static Future<void> openPendingApprovals() async {
    if (_opening) return;
    _opening = true;
    try {
      for (var i = 0; i < 60; i++) {
        if (E2ee.keyring != null &&
            E2eeSession.screen.value == E2eeScreen.none &&
            ToastService.navigatorKey.currentContext != null) {
          break;
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
      final context = ToastService.navigatorKey.currentContext;
      if (context == null || E2ee.keyring == null) return;
      if (!await E2eeSession.canApproveLogins()) return;
      final me = Supabase.instance.client.auth.currentUser?.id;
      final all = (await E2ee.members()).where((m) => m.waiting).toList();
      // The ones who asked this user first; otherwise everyone waiting that
      // this user may approve.
      final mine = all.where((m) => m.requestedApproverId == me).toList();
      final waiting = mine.isNotEmpty ? mine : all;
      if (!context.mounted) return;
      if (waiting.isEmpty) {
        ToastService.show('No one is waiting for approval right now');
        return;
      }
      if (waiting.length == 1) {
        await approve(context, waiting.first);
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (_) => _WaitingMembersDialog(members: waiting),
      );
    } catch (e) {
      ToastService.show(e2eeErrorText(e), type: ToastType.error);
    } finally {
      _opening = false;
    }
  }

  static bool _opening = false;

  /// Account tabs (Settings → Account, with MEMBER APPROVALS) on screen. The
  /// automatic "Approval needed" pop-up stays away while the user is there:
  /// the card shows the request itself.
  static int sectionsOnScreen = 0;

  /// Approve / waiting-members dialogs open right now. The pop-up waits for
  /// them to close, so it never lands on top of the password field.
  static final approvalDialogs = ValueNotifier<int>(0);

  /// True while the user is already busy with approvals.
  static bool get busyWithApprovals =>
      _opening || approvalDialogs.value > 0 || sectionsOnScreen > 0;
}

/// ACCOUNT RECOVERY (admins) and MEMBER APPROVALS (admins, and members
/// with the Login Approval permission), in the Settings style.
class E2eeAccountSections extends StatefulWidget {
  const E2eeAccountSections({
    super.key,
    this.divider,
    this.focusApprovals = false,
  });

  /// The host's row divider; a default one otherwise.
  final Widget Function(BuildContext context)? divider;

  /// Opened from an approval notification (phone): scroll MEMBER APPROVALS
  /// into view once it is loaded.
  final bool focusApprovals;

  @override
  State<E2eeAccountSections> createState() => _E2eeAccountSectionsState();
}

class _E2eeAccountSectionsState extends State<E2eeAccountSections> {
  List<E2eeMember>? _members;
  String? _error;
  bool _loading = true;
  bool _canApprove = false;
  final _approvalsKey = GlobalKey();
  bool _focused = false;

  String get _state => Globals.firmDetails?.e2eeState ?? 'off';
  bool get _unlocked => E2ee.keyring != null;

  @override
  void initState() {
    super.initState();
    _canApprove = _isAdmin;
    E2eeAccountActions.sectionsOnScreen++;
    E2eeSession.waitingList.addListener(_onWaitingChanged);
    _load();
  }

  @override
  void dispose() {
    E2eeAccountActions.sectionsOnScreen--;
    E2eeSession.waitingList.removeListener(_onWaitingChanged);
    super.dispose();
  }

  // Someone new waits (push / poll): refresh the member list.
  void _onWaitingChanged() {
    if (!_loading && _canApprove) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final canApprove = await E2eeSession.canApproveLogins();
      // Nothing to read while the firm is not encrypted or locked here.
      final active = _state != 'off' && _unlocked;
      final members = active && canApprove ? await E2ee.members() : null;
      if (!mounted) return;
      setState(() {
        _canApprove = canApprove;
        _members = members;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e2eeErrorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
      _focusApprovals();
    }
  }

  /// Scrolls MEMBER APPROVALS to the top of the page, once.
  void _focusApprovals() {
    if (!widget.focusApprovals || _focused || !mounted) return;
    _focused = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _approvalsKey.currentContext;
      if (target == null || !target.mounted) return;
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        alignment: 0.02,
      );
    });
  }

  Widget _divider(BuildContext context) =>
      widget.divider?.call(context) ??
      Divider(
        height: 1,
        indent: 72,
        color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.2),
      );

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: Globals.firmDetailsListenable,
      builder: (context, _, _) => _buildSections(context),
    );
  }

  Widget _buildSections(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final on = _state == 'on';
    final (stateLabel, stateColor) = switch (_state) {
      'on' => ('On', Colors.green),
      'migrating' => ('Being set up', Colors.orange),
      _ => ('Off', scheme.error),
    };
    final recoveryRows = <Widget>[
      E2eeSettingsTile(
        icon: on
            ? Icons.verified_user_outlined
            : Icons.no_encryption_gmailerrorred_outlined,
        title: 'End-to-end encryption',
        subtitle: on
            ? 'Cases, hearings, tasks, invoices, expenses, approvals and '
                  'your uploaded files in cloud storage are encrypted on your '
                  'devices. Only your team can read them.'
            : "Your firm's data is protected by Avdok's access rules but not "
                  'end-to-end encrypted yet.',
        trailing: _StatusChip(label: stateLabel, color: stateColor),
      ),
      if (!on)
        E2eeSettingsTile(
          icon: Icons.shield_outlined,
          title: _state == 'off'
              ? 'Secure your firm data'
              : 'Finish securing your data',
          subtitle: 'Turn on end-to-end encryption for the whole firm',
          onTap: E2eeSession.openSecureFirm,
        ),
      if (_state != 'off' && _unlocked)
        E2eeSettingsTile(
          icon: Icons.vpn_key_outlined,
          title: 'Create a new recovery key',
          subtitle:
              'Needs your login password. Use it if the old key is lost or '
              'may have been seen.',
          onTap: () => E2eeAccountActions.newRecoveryKey(context),
        ),
    ];

    final members = _members;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Account recovery: admins only.
        if (_isAdmin) ...[
          const E2eeSettingsHeader('ACCOUNT RECOVERY'),
          E2eeSettingsGroup(
            children: [
              for (var i = 0; i < recoveryRows.length; i++) ...[
                if (i > 0) _divider(context),
                recoveryRows[i],
              ],
            ],
          ),
          const SizedBox(height: 24),
        ],
        // Member approvals: admins, and members whose Login Approval
        // permission is on.
        if (_canApprove && _state != 'off') ...[
          KeyedSubtree(
            key: _approvalsKey,
            child: const E2eeSettingsHeader('MEMBER APPROVALS'),
          ),
          E2eeSettingsGroup(
            children: [
              if (members == null && _loading)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              else if (members == null || members.isEmpty)
                const E2eeSettingsTile(
                  icon: Icons.groups_outlined,
                  title: 'No members to approve',
                  subtitle:
                      'People who can ask you to approve their sign-in show '
                      'here.',
                )
              else
                for (var i = 0; i < members.length; i++) ...[
                  if (i > 0) _divider(context),
                  _memberTile(context, members[i]),
                ],
            ],
          ),
          const SizedBox(height: 24),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 16, left: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _error!,
                    style: TextStyle(color: scheme.error, fontSize: 12),
                  ),
                ),
                TextButton(onPressed: _load, child: const Text('Retry')),
              ],
            ),
          ),
      ],
    );
  }

  Widget _memberTile(BuildContext context, E2eeMember m) {
    return _MemberApprovalCard(
      key: ValueKey('${m.userId}-${m.hasCurrentKey}-${m.requestedAt}'),
      member: m,
      onApprove: () async {
        if (await E2eeAccountActions.approve(context, m)) _load();
      },
    );
  }
}

/// One member: photo, name, designation, who approved / was asked (with their
/// photo and designation), and the devices they are signed in on, each with
/// an Approve button (waiting) or a tick (approved).
class _MemberApprovalCard extends StatefulWidget {
  const _MemberApprovalCard({
    super.key,
    required this.member,
    required this.onApprove,
  });

  final E2eeMember member;
  final Future<void> Function() onApprove;

  @override
  State<_MemberApprovalCard> createState() => _MemberApprovalCardState();
}

class _MemberApprovalCardState extends State<_MemberApprovalCard> {
  List<E2eeMemberDevice> _devices = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadDevices();
  }

  Future<void> _loadDevices() async {
    try {
      final d = await E2ee.memberDevices(widget.member.userId);
      if (mounted) setState(() => _devices = d);
    } catch (e) {
      debugPrint('E2ee: member devices: $e');
    }
  }

  Future<void> _signOutDevice(E2eeMemberDevice d, String memberName) async {
    final done = await confirmWithPassword(
      context,
      icon: Icons.logout_rounded,
      title: 'Sign out this device?',
      message:
          '$memberName will be signed out of ${d.name}. They can sign in '
          'again with their password. Enter your password to confirm.',
      actionLabel: 'Sign out',
      destructive: true,
      action: (password) => E2ee.signOutMemberDevice(
        userId: widget.member.userId,
        device: d,
        password: password,
      ),
    );
    if (!done) return;
    ToastService.show('${d.name} signed out');
    _loadDevices();
  }

  Future<void> _approve() async {
    setState(() => _busy = true);
    try {
      await widget.onApprove();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static IconData _deviceIcon(String? type) {
    switch (type) {
      case 'mobile':
        return Icons.smartphone_rounded;
      case 'tablet':
        return Icons.tablet_mac_rounded;
      case 'desktop':
        return Icons.laptop_mac_rounded;
      case 'web':
        return Icons.language_rounded;
      default:
        return Icons.devices_rounded;
    }
  }

  Widget _approveButton() => _busy
      ? const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        )
      : ElevatedButton(onPressed: _approve, child: const Text('Approve'));

  Widget _approverRow(
    BuildContext context, {
    required String label,
    required String? name,
    required String? image,
    required String? designation,
    String? when,
  }) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final who = name ?? 'Someone';
    return Row(
      children: [
        AdaptiveProfileAvatar(imageUrl: image, name: who, radius: 14),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$label $who',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if ((designation != null && designation.isNotEmpty) ||
                  when != null)
                Text(
                  [
                    if (designation != null && designation.isNotEmpty)
                      designation,
                    ?when,
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.member;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = scheme.onSurface.withValues(alpha: 0.6);
    final me = Supabase.instance.client.auth.currentUser?.id;
    final name = m.name ?? m.email ?? 'Member';
    final role = m.isAdmin ? 'Admin' : m.designationName;

    final String status;
    Widget? approver;
    if (m.hasCurrentKey) {
      status = 'Approved';
      if (m.approvedByName != null) {
        approver = _approverRow(
          context,
          label: 'Approved by',
          name: m.approvedByName,
          image: m.approvedByImage,
          designation: m.approvedByDesignation,
          when: m.approvedAt == null
              ? null
              : DateFormat('d MMM yyyy').format(m.approvedAt!),
        );
      }
    } else if (m.publicKey == null) {
      status = 'Has not signed in on the new version yet';
    } else if (m.requestedApproverId == null) {
      status = 'Waiting for approval';
    } else if (m.requestedApproverId == me) {
      status = 'Asked you to approve';
    } else {
      status = 'Waiting for approval';
      approver = _approverRow(
        context,
        label: 'Asked',
        name: m.requestedApproverName,
        image: m.requestedApproverImage,
        designation: m.requestedApproverDesignation,
      );
    }

    final showDevices = _devices.isNotEmpty && m.publicKey != null;
    Widget approverBox(Widget child) => Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outline.withValues(alpha: 0.3)),
      ),
      child: child,
    );

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AdaptiveProfileAvatar(
                imageUrl: m.userImage,
                name: name,
                radius: 20,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (role != null && role.isNotEmpty)
                      Text(
                        role,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    const SizedBox(height: 2),
                    Text(
                      status,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: m.hasCurrentKey ? Colors.green : muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              if (!showDevices && m.waiting)
                _approveButton()
              else if (!showDevices && m.hasCurrentKey)
                const Icon(Icons.check_circle_rounded, color: Colors.green),
            ],
          ),
          // Without a device list the approver sits right under the member;
          // with one, it is shown under each device (name → devices → approver).
          if (approver != null && !showDevices) ...[
            const SizedBox(height: 12),
            approverBox(approver),
          ],
          if (showDevices) ...[
            const SizedBox(height: 12),
            for (final d in _devices)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surface.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: scheme.outline.withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(_deviceIcon(d.type), size: 20, color: muted),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                d.name,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (d.lastActiveAt != null)
                                Text(
                                  'Last active '
                                  '${DateFormat('d MMM, h:mm a').format(d.lastActiveAt!)}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: muted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        if (m.hasCurrentKey)
                          const Icon(
                            Icons.check_circle_rounded,
                            color: Colors.green,
                          )
                        else if (m.waiting)
                          _approveButton(),
                        if (d.sessionIds.isNotEmpty)
                          IconButton(
                            tooltip: 'Sign out this device',
                            icon: Icon(
                              Icons.logout_rounded,
                              size: 20,
                              color: scheme.error,
                            ),
                            onPressed: () => _signOutDevice(d, name),
                          ),
                      ],
                    ),
                    if (approver != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: approverBox(approver),
                      ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// ── Dialogs ────────────────────────────────────────────────────────────────
// Stateful so the fields' controllers live as long as the dialog (they are
// still read while it animates out).

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog();

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _current = TextEditingController();
  final _pass = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _pass.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_current.text.isEmpty) {
      return setState(() => _error = 'Enter your current password.');
    }
    final e = e2eeNewPasswordError(_pass.text, _confirm.text);
    if (e != null) return setState(() => _error = e);
    if (_pass.text == _current.text) {
      return setState(
        () => _error = 'Choose a password different from the current one.',
      );
    }
    if (!Globals.checkInternetWithToast()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await E2eePassword.change(_current.text, _pass.text);
      if (mounted) Navigator.pop(context);
      ToastService.show('Password changed');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is E2eeWrongPassword
            ? 'The current password is not correct.'
            : e2eeErrorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _AccountDialog(
      icon: Icons.password_rounded,
      title: 'Change Password',
      subtitle:
          'Your password also protects your encryption keys. Use the new one '
          'to sign in on every device.',
      busy: _busy,
      actionLabel: 'Change Password',
      onAction: _submit,
      children: [
        E2eeAccountPasswordField(
          controller: _current,
          title: 'Current Password',
          autofocus: true,
          enabled: !_busy,
        ),
        const SizedBox(height: 16),
        E2eeAccountPasswordField(
          controller: _pass,
          title: 'New Password',
          hint: '8+ characters',
          enabled: !_busy,
        ),
        const SizedBox(height: 16),
        E2eeAccountPasswordField(
          controller: _confirm,
          title: 'Confirm New Password',
          enabled: !_busy,
        ),
        _DialogError(_error),
      ],
    );
  }
}

/// Pops true once [member] is approved, after the admin's login password
/// checks out.
class _ApproveMemberDialog extends StatefulWidget {
  const _ApproveMemberDialog({required this.member});

  final E2eeMember member;

  @override
  State<_ApproveMemberDialog> createState() => _ApproveMemberDialogState();
}

class _ApproveMemberDialogState extends State<_ApproveMemberDialog> {
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  String get _who => widget.member.name ?? widget.member.email ?? 'this member';

  @override
  void initState() {
    super.initState();
    E2eeAccountActions.approvalDialogs.value++;
  }

  @override
  void dispose() {
    E2eeAccountActions.approvalDialogs.value--;
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_password.text.isEmpty) {
      return setState(() => _error = 'Enter your login password.');
    }
    if (!Globals.checkInternetWithToast()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Wrong password: E2eeWrongPassword, and nothing is approved.
      await E2eePassword.verify(_password.text);
      final ids = e2eeIds();
      await E2ee.approve(
        firmId: ids.firmId,
        adminUid: ids.uid,
        member: widget.member,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is E2eeWrongPassword
            ? 'The password is not correct.'
            : e2eeErrorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = widget.member.email;
    return _AccountDialog(
      icon: Icons.how_to_reg_rounded,
      framed: true,
      title: 'Approve $_who?',
      subtitle:
          '${widget.member.name != null && email != null ? '$_who ($email)' : _who} '
          "is waiting to open your firm's encrypted data. Enter your login "
          'password to approve. If you do not know this person, cancel.',
      busy: _busy,
      actionLabel: 'Approve',
      onAction: _submit,
      children: [
        E2eeAccountPasswordField(
          controller: _password,
          title: 'Your Login Password',
          autofocus: true,
          enabled: !_busy,
        ),
        _DialogError(_error),
      ],
    );
  }
}

/// Several members wait: pick one to approve.
class _WaitingMembersDialog extends StatefulWidget {
  const _WaitingMembersDialog({required this.members});

  final List<E2eeMember> members;

  @override
  State<_WaitingMembersDialog> createState() => _WaitingMembersDialogState();
}

class _WaitingMembersDialogState extends State<_WaitingMembersDialog> {
  late final List<E2eeMember> _left = [...widget.members];

  @override
  void initState() {
    super.initState();
    E2eeAccountActions.approvalDialogs.value++;
  }

  @override
  void dispose() {
    E2eeAccountActions.approvalDialogs.value--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _AccountDialog(
      icon: Icons.how_to_reg_rounded,
      framed: true,
      title: 'Waiting for approval',
      subtitle: 'These members are waiting to open your firm\'s data.',
      actionLabel: 'Done',
      onAction: () async => Navigator.pop(context),
      showCancel: false,
      children: [
        for (final m in _left)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: scheme.surfaceContainerHighest,
                  child: Text(
                    (m.name ?? m.email ?? '?')
                        .trim()
                        .characters
                        .first
                        .toUpperCase(),
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.name ?? m.email ?? 'Member',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (m.name != null && m.email != null)
                        Text(
                          m.email!,
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                    ],
                  ),
                ),
                ElevatedButton(
                  onPressed: () async {
                    if (await E2eeAccountActions.approve(context, m)) {
                      if (!mounted) return;
                      setState(() => _left.remove(m));
                      if (_left.isEmpty && context.mounted) {
                        Navigator.pop(context);
                      }
                    }
                  },
                  child: const Text('Approve'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Pops with the new recovery key, made only after the password checks out.
class _NewRecoveryKeyDialog extends StatefulWidget {
  const _NewRecoveryKeyDialog();

  @override
  State<_NewRecoveryKeyDialog> createState() => _NewRecoveryKeyDialogState();
}

class _NewRecoveryKeyDialogState extends State<_NewRecoveryKeyDialog> {
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_password.text.isEmpty) {
      return setState(() => _error = 'Enter your login password.');
    }
    if (!Globals.checkInternetWithToast()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Wrong password: E2eeWrongPassword, and nothing is created.
      await E2eePassword.verify(_password.text);
      final ids = e2eeIds();
      final key = await E2ee.newRecoveryKey(
        uid: ids.uid,
        firmId: ids.firmId,
        currentVersion: Globals.firmDetails?.e2eeKeyVersion ?? 1,
      );
      if (mounted) Navigator.pop(context, key);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is E2eeWrongPassword
            ? 'The password is not correct.'
            : e2eeErrorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _AccountDialog(
      icon: Icons.vpn_key_rounded,
      title: 'New Recovery Key',
      subtitle:
          'Enter your login password to continue. Your current recovery key '
          'stops working, and you download the new one right away.',
      busy: _busy,
      actionLabel: 'Verify & Create',
      onAction: _submit,
      children: [
        E2eeAccountPasswordField(
          controller: _password,
          title: 'Login Password',
          autofocus: true,
          enabled: !_busy,
        ),
        _DialogError(_error),
      ],
    );
  }
}

// ── Settings-style building blocks ─────────────────────────────────────────

/// A Settings section title (PROFILE, ACCOUNT, ...).
class E2eeSettingsHeader extends StatelessWidget {
  const E2eeSettingsHeader(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, left: 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

/// A rounded Settings group around rows.
class E2eeSettingsGroup extends StatelessWidget {
  const E2eeSettingsGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colorScheme.outline, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

/// A Settings row: icon box, title, subtitle, and a chevron when tappable
/// (or [trailing]).
class E2eeSettingsTile extends StatelessWidget {
  const E2eeSettingsTile({
    super.key,
    this.icon,
    this.leading,
    this.avatar,
    required this.title,
    this.subtitle,
    this.subtitleWidget,
    this.trailing,
    this.onTap,
  });

  final IconData? icon;

  /// In the icon box instead of [icon].
  final Widget? leading;

  /// Replaces the icon box (a profile picture).
  final Widget? avatar;
  final String title;
  final String? subtitle;
  final Widget? subtitleWidget;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final row = Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          avatar ??
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child:
                    leading ??
                    Icon(icon, size: 20, color: colorScheme.onSurface),
              ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle != null || subtitleWidget != null) ...[
                  const SizedBox(height: 2),
                  DefaultTextStyle.merge(
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                    child: subtitleWidget ?? Text(subtitle!),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 12),
            trailing!,
          ] else if (onTap != null)
            Icon(
              Icons.chevron_right_rounded,
              color: colorScheme.onSurface.withValues(alpha: 0.4),
              size: 20,
            ),
        ],
      ),
    );
    if (onTap == null) return row;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        child: row,
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// A password field in the app's form style (CustomTextField) with show /
/// hide.
class E2eeAccountPasswordField extends StatefulWidget {
  const E2eeAccountPasswordField({
    super.key,
    required this.controller,
    required this.title,
    this.hint,
    this.autofocus = false,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String title;
  final String? hint;
  final bool autofocus;
  final bool enabled;

  @override
  State<E2eeAccountPasswordField> createState() =>
      _E2eeAccountPasswordFieldState();
}

class _E2eeAccountPasswordFieldState extends State<E2eeAccountPasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    return CustomTextField(
      controller: widget.controller,
      title: widget.title,
      hintText: widget.hint ?? widget.title,
      isRequired: true,
      validate: false,
      autofocus: widget.autofocus,
      readOnly: !widget.enabled,
      obscureText: _hidden,
      autocorrect: false,
      enableSuggestions: false,
      showLeadingIcon: true,
      leadingIcon: Icons.lock_outline_rounded,
      suffix: IconButton(
        tooltip: _hidden ? 'Show' : 'Hide',
        iconSize: 18,
        icon: Icon(
          _hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
        ),
        onPressed: () => setState(() => _hidden = !_hidden),
      ),
    );
  }
}

/// Asks the signed-in user for their login password before an action that
/// needs it (Terminate, Pause / Resume a user). The dialog stays open and
/// busy while [action] runs with the typed password; a
/// [PasswordCheckFailed] (or any other error) shows under the field so the
/// user can try again. True once [action] completed.
Future<bool> confirmWithPassword(
  BuildContext context, {
  required IconData icon,
  required String title,
  required String message,
  required String actionLabel,
  required Future<void> Function(String password) action,
  bool destructive = false,
}) async {
  final done = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PasswordConfirmDialog(
      icon: icon,
      title: title,
      message: message,
      actionLabel: actionLabel,
      action: action,
      destructive: destructive,
    ),
  );
  return done == true;
}

class _PasswordConfirmDialog extends StatefulWidget {
  const _PasswordConfirmDialog({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.action,
    required this.destructive,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final Future<void> Function(String password) action;
  final bool destructive;

  @override
  State<_PasswordConfirmDialog> createState() => _PasswordConfirmDialogState();
}

class _PasswordConfirmDialogState extends State<_PasswordConfirmDialog> {
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_password.text.isEmpty) {
      return setState(() => _error = 'Enter your password.');
    }
    if (!Globals.checkInternetWithToast()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.action(_password.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is PasswordCheckFailed || e is String
            ? e.toString()
            : e2eeErrorText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _AccountDialog(
      icon: widget.icon,
      title: widget.title,
      subtitle: widget.message,
      busy: _busy,
      destructive: widget.destructive,
      actionLabel: widget.actionLabel,
      onAction: _submit,
      children: [
        E2eeAccountPasswordField(
          controller: _password,
          title: 'Your Password',
          hint: 'Enter your login password',
          autofocus: true,
          enabled: !_busy,
        ),
        _DialogError(_error),
      ],
    );
  }
}

class _DialogError extends StatelessWidget {
  const _DialogError(this.text);

  final String? text;

  @override
  Widget build(BuildContext context) {
    if (text == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 16, color: scheme.error),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text!,
              style: GoogleFonts.poppins(fontSize: 12, color: scheme.error),
            ),
          ),
        ],
      ),
    );
  }
}

/// A dialog in the style of the app's Settings dialogs (Change Email).
class _AccountDialog extends StatelessWidget {
  const _AccountDialog({
    required this.icon,
    required this.title,
    required this.children,
    required this.actionLabel,
    required this.onAction,
    this.subtitle,
    this.busy = false,
    this.showCancel = true,
    this.destructive = false,
    this.framed = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final String actionLabel;
  final Future<void> Function()? onAction;
  final bool busy;
  final bool showCancel;

  /// Red action button and icon (Terminate, Pause).
  final bool destructive;

  /// Same content, in a card with a header and a footer.
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (framed) {
      return E2eeDialogFrame(
        icon: icon,
        title: title,
        destructive: destructive,
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (subtitle != null) ...[
              Text(
                subtitle!,
                style: GoogleFonts.poppins(
                  fontSize: 13,
                  color: scheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
              const SizedBox(height: 16),
            ],
            ...children,
          ],
        ),
        actions: [
          if (showCancel)
            TextButton(
              onPressed: busy ? null : () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ElevatedButton(
            onPressed: busy || onAction == null ? null : () => onAction!(),
            style: destructive
                ? ElevatedButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  )
                : null,
            child: busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(actionLabel),
          ),
        ],
      );
    }
    final width = MediaQuery.sizeOf(context).width;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outline.withValues(alpha: 0.8)),
      ),
      backgroundColor: scheme.surface,
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: (destructive ? scheme.error : scheme.primary).withValues(
                alpha: 0.1,
              ),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              color: destructive ? scheme.error : scheme.primary,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: width > 600 ? 420 : width,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (subtitle != null) ...[
                Text(
                  subtitle!,
                  style: GoogleFonts.poppins(
                    fontSize: 13,
                    color: scheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              ...children,
            ],
          ),
        ),
      ),
      actions: [
        if (showCancel)
          TextButton(
            onPressed: busy ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ElevatedButton(
          onPressed: busy || onAction == null ? null : () => onAction!(),
          style: destructive
              ? ElevatedButton.styleFrom(
                  backgroundColor: scheme.error,
                  foregroundColor: scheme.onError,
                )
              : null,
          child: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(actionLabel),
        ),
      ],
    );
  }
}
