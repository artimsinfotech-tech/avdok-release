import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../Global/toast/toast_service.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../../../services/member_pause.dart';
import '../../../Encryption/e2ee_account_sections.dart';

/// Pause / resume state of members whose details are open, by `users.id`,
/// shared by [PauseUserButton] and [PausedTag].
final ValueNotifier<Map<String, bool>> _pausedMembers = ValueNotifier({});

void _setPaused(String memberId, bool paused) =>
    _pausedMembers.value = {..._pausedMembers.value, memberId: paused};

/// Whether the signed-in user may pause [user]: admins, for a member with a
/// sign-in who is not themselves and not the firm owner. The server checks
/// the same again.
bool canPauseUser(AppUser user) {
  final me = Globals.userDetails;
  final isAdmin = me != null && (me.admin == true || me.adminAdvocate == true);
  final authId = user.userId;
  if (!isAdmin || authId == null || authId.isEmpty) return false;
  if (user.terminated || user.isUser != true) return false;
  if (authId == Supabase.instance.client.auth.currentUser?.id) return false;
  final owner = Globals.firmDetails?.ownerId;
  return owner == null || owner.isEmpty || owner != authId;
}

/// "Sign-in paused" tag for a paused member (shown by User Settings).
class PausedTag extends StatelessWidget {
  const PausedTag({super.key, required this.memberId});

  /// The member's `users.id`.
  final String memberId;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, bool>>(
      valueListenable: _pausedMembers,
      builder: (context, paused, _) {
        if (paused[memberId] != true) return const SizedBox.shrink();
        final color = Theme.of(context).colorScheme.error;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Tooltip(
              message:
                  'Signed out of every device and cannot sign in until you '
                  'resume them.',
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: color.withValues(alpha: 0.4)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.pause_circle_outline_rounded,
                      size: 15,
                      color: color,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Sign-in paused',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// "Pause User" / "Resume User" in User Settings. Both ask for the admin's
/// password first. Shows nothing when [canPauseUser] is false.
class PauseUserButton extends StatefulWidget {
  const PauseUserButton({super.key, required this.user});

  final AppUser user;

  @override
  State<PauseUserButton> createState() => _PauseUserButtonState();
}

class _PauseUserButtonState extends State<PauseUserButton> {
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PauseUserButton old) {
    super.didUpdateWidget(old);
    if (old.user.id != widget.user.id) {
      _loaded = false;
      _load();
    }
  }

  Future<void> _load() async {
    final id = widget.user.id;
    final paused = await MemberPause.isPaused(id);
    if (!mounted || widget.user.id != id) return;
    if (paused != null) _setPaused(id, paused);
    setState(() => _loaded = paused != null);
  }

  Future<void> _toggle(bool pause) async {
    final user = widget.user;
    final trimmed = user.name?.trim() ?? '';
    final name = trimmed.isEmpty ? 'this user' : trimmed;
    final done = await confirmWithPassword(
      context,
      icon: pause
          ? Icons.pause_circle_outline_rounded
          : Icons.play_arrow_rounded,
      title: pause ? 'Pause User' : 'Resume User',
      message: pause
          ? '$name will be signed out of every device and cannot sign in '
                'until you resume them. Enter your password to confirm.'
          : '$name will be able to sign in again. Enter your password to '
                'confirm.',
      actionLabel: pause ? 'Pause' : 'Resume',
      destructive: pause,
      action: (password) => MemberPause.setPaused(
        memberId: user.id,
        paused: pause,
        password: password,
      ),
    );
    if (!done) return;
    _setPaused(user.id, pause);
    ToastService.show(
      pause ? '$name is paused' : '$name can sign in again',
      type: ToastType.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!canPauseUser(widget.user) || !_loaded) return const SizedBox.shrink();
    return ValueListenableBuilder<Map<String, bool>>(
      valueListenable: _pausedMembers,
      builder: (context, paused, _) {
        final isPaused = paused[widget.user.id] == true;
        final scheme = Theme.of(context).colorScheme;
        final color = isPaused ? scheme.primary : const Color(0xFFB45309);
        return OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: color,
            side: BorderSide(color: color.withValues(alpha: 0.6)),
            enabledMouseCursor: SystemMouseCursors.click,
          ),
          icon: Icon(
            isPaused
                ? Icons.play_arrow_rounded
                : Icons.pause_circle_outline_rounded,
            size: 16,
          ),
          label: Text(isPaused ? 'Resume User' : 'Pause User'),
          onPressed: () => _toggle(!isPaused),
        );
      },
    );
  }
}
