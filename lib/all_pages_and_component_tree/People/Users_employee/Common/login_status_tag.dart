import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Admin: a tag on an app user who has not signed in yet, or still has the
/// starting password (the 12345678 default or the one the admin set). Shows
/// nothing otherwise, and nothing for non-admins (the server tells them
/// nothing).
class LoginStatusTag extends StatefulWidget {
  const LoginStatusTag({super.key, required this.userId});

  /// The member's auth user id (`users.user_id`).
  final String? userId;

  /// Forgets the cached statuses (after creating an account).
  static void invalidate() => _LoginStatusTagState._all = null;

  @override
  State<LoginStatusTag> createState() => _LoginStatusTagState();
}

typedef _Status = ({bool neverSignedIn, bool startingPassword});

class _LoginStatusTagState extends State<LoginStatusTag> {
  /// One request for every tag on screen; kept for a minute.
  static Future<Map<String, _Status>>? _all;
  static DateTime? _loadedAt;

  static Future<Map<String, _Status>> _load() {
    final fresh =
        _loadedAt != null &&
        DateTime.now().difference(_loadedAt!) < const Duration(minutes: 1);
    if (_all != null && fresh) return _all!;
    _loadedAt = DateTime.now();
    return _all = () async {
      try {
        final rows =
            await Supabase.instance.client.rpc('firm_login_status') as List;
        return {
          for (final r in rows.cast<Map<String, dynamic>>())
            r['user_id'] as String: (
              neverSignedIn: r['never_signed_in'] == true,
              startingPassword: r['starting_password'] == true,
            ),
        };
      } catch (e) {
        debugPrint('LoginStatusTag: $e');
        _all = null;
        return <String, _Status>{};
      }
    }();
  }

  _Status? _status;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(LoginStatusTag old) {
    super.didUpdateWidget(old);
    if (old.userId != widget.userId) _fetch();
  }

  Future<void> _fetch() async {
    final id = widget.userId;
    if (id == null) return;
    final all = await _load();
    if (mounted && widget.userId == id) setState(() => _status = all[id]);
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    if (s == null || !(s.neverSignedIn || s.startingPassword)) {
      return const SizedBox.shrink();
    }
    final text = s.neverSignedIn
        ? 'Has not signed in yet'
        : 'Starting password not changed yet';
    final tip = s.neverSignedIn
        ? 'They sign in with their email and the starting password, then '
              'choose their own.'
        : 'They signed in but have not chosen their own password yet. They '
              'are asked to at their next sign-in.';
    const color = Color(0xFFB45309);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: tip,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: color.withValues(alpha: 0.4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  s.neverSignedIn
                      ? Icons.schedule_rounded
                      : Icons.password_rounded,
                  size: 15,
                  color: color,
                ),
                const SizedBox(width: 6),
                Text(
                  text,
                  style: const TextStyle(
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
  }
}
