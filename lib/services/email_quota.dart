import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:avdok/Global/functions/ist_time.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/services/globals.dart';

/// The monthly email allowance of the firm's plan.
///
/// Emails to people outside the firm (clients) count toward
/// `subscriptions.max_emails_per_month`, per IST calendar month. Emails to the
/// firm's own users and one-time verification codes don't. The `send_email`
/// edge function decides what counts (only it knows who is in the firm),
/// enforces it and answers `EMAIL_LIMIT_REACHED`; this class turns that reply
/// into a clear dialog instead of a vague failure.
class EmailQuota {
  EmailQuota._();

  /// Server error codes from `send_email`.
  static const limitReached = 'EMAIL_LIMIT_REACHED';
  static const planInactive = 'PLAN_INACTIVE';

  /// The `error` code in a failed `send_email` call, if any. Accepts the
  /// [FunctionException] thrown for non-2xx replies or a response body map.
  static String? errorCode(Object? e) {
    final details = e is FunctionException ? e.details : e;
    if (details is Map && details['error'] is String) {
      return details['error'] as String;
    }
    return null;
  }

  static bool isLimitError(Object? e) => errorCode(e) == limitReached;

  /// Shows the right message when [e] is a quota / plan error from
  /// `send_email`. Returns true when it handled it (the caller should then
  /// stay quiet), false for any other error.
  static bool handleSendError(Object? e) {
    final code = errorCode(e);
    if (code == limitReached) {
      final details = e is FunctionException ? e.details : e;
      final map = details is Map ? details : const {};
      showLimitReachedDialog(
        limit: (map['limit'] as num?)?.toInt(),
        resetsAt: DateTime.tryParse('${map['resets_at'] ?? ''}'),
      );
      return true;
    }
    if (code == planInactive) {
      ToastService.show(
        'Your plan is not active. Please subscribe to send emails.',
        type: ToastType.error,
      );
      return true;
    }
    return false;
  }

  static bool _dialogOpen = false;

  /// "Email limit reached" dialog, shown over whatever page is open.
  static void showLimitReachedDialog({int? limit, DateTime? resetsAt}) {
    final context = ToastService.navigatorKey.currentContext;
    if (context == null || !context.mounted || _dialogOpen) return;
    _dialogOpen = true;

    final user = Globals.userDetails;
    final isAdmin = user?.admin == true || user?.adminAdvocate == true;
    final reset = resetsAt == null
        ? null
        : DateFormat('d MMM yyyy').format(IstTime.toIst(resetsAt));
    final allowance = limit != null && limit > 0
        ? 'all $limit emails'
        : 'all the emails';

    showDialog<void>(
      context: context,
      builder: (ctx) {
        final colorScheme = Theme.of(ctx).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          icon: Icon(
            Icons.mark_email_unread_outlined,
            color: colorScheme.error,
            size: 32,
          ),
          title: const Text('Email limit reached'),
          content: Text(
            'New emails can\'t be sent. Your firm has used $allowance included '
            'in its plan this month.'
            '${reset != null ? ' The limit resets on $reset.' : ''}'
            '${isAdmin ? ' Upgrade your plan for a higher limit.' : ' Please ask your firm admin about upgrading the plan.'}'
            '\n\nEmails to your own team and verification codes are not affected.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('OK'),
            ),
          ],
        );
      },
    ).then((_) => _dialogOpen = false);
  }
}
