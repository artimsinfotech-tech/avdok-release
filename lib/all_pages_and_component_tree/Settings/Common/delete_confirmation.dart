import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../Global/message_body/delete_account_body.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../services/auth_services.dart';
import '../../../services/globals.dart';
import '../../Onboarding/Common/onboarding_page.dart';

/// OTP-verified confirmation for permanently deleting a firm and all its data.
///
/// Flow:
/// 1. On open, a 6-digit code is sent automatically to the signed-in user's
///    email (read from [Globals.userDetails]).
/// 2. The user enters the code. It is verified locally against the generated
///    value, the same way [AdminChangeEmailDialog] does.
/// 3. On success the `delete_firm_all` edge function is invoked with
///    `firm_id` (firms.id) and `user_id` (users.user_id). The function rejects
///    the request unless that user is the firm owner.
/// 4. The session is signed out and the app returns to onboarding, because the
///    auth user no longer exists server-side.
class DeleteConfirmationDialog {
  static Future<void> show({required BuildContext context}) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _DeleteConfirmationContent(),
    );
  }
}

class _DeleteConfirmationContent extends StatefulWidget {
  const _DeleteConfirmationContent();

  @override
  State<_DeleteConfirmationContent> createState() =>
      _DeleteConfirmationContentState();
}

class _DeleteConfirmationContentState
    extends State<_DeleteConfirmationContent> {
  final TextEditingController _pinController = TextEditingController();
  final FocusNode _pinFocusNode = FocusNode();

  String? _generatedOtp;
  bool _isSendingOtp = false;
  bool _isDeleting = false;
  int _countdown = 0;
  Timer? _timer;

  String get _email => Globals.userDetails?.email ?? '';
  String get _name => Globals.userDetails?.name ?? 'there';

  bool get _isCodeSent => _generatedOtp != null;
  bool get _busy => _isSendingOtp || _isDeleting;

  @override
  void initState() {
    super.initState();
    // Send the code as soon as the dialog opens.
    WidgetsBinding.instance.addPostFrameCallback((_) => _sendOtp());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pinController.dispose();
    _pinFocusNode.dispose();
    super.dispose();
  }

  void _startCountdown() {
    _timer?.cancel();
    _countdown = 60;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() {
        if (_countdown > 0) {
          _countdown--;
        } else {
          t.cancel();
        }
      });
    });
  }

  Future<void> _sendOtp() async {
    if (_isSendingOtp || _countdown > 0) return;
    if (!Globals.checkInternetWithToast()) return;

    if (_email.isEmpty) {
      ToastService.show(
        'No email found on your account. Please contact support.',
        type: ToastType.error,
      );
      return;
    }

    setState(() => _isSendingOtp = true);

    try {
      final otp = (100000 + Random().nextInt(900000)).toString();

      await Supabase.instance.client.functions.invoke(
        'send_email',
        body: {
          'to': _email,
          // One-time code: not counted toward the plan's email limit.
          'purpose': 'verification',
          'subject': 'Confirm deletion of your Avdok account',
          'html': deleteAccountTemplate(
            otp: otp,
            userName: _name,
            email: _email,
          ),
          'skip_user_check':
              true, // recipient is an existing user — skip the duplicate-email gate
        },
      );

      if (!mounted) return;
      setState(() => _generatedOtp = otp);
      _startCountdown();

      ToastService.show(
        'Verification code sent to $_email',
        type: ToastType.success,
      );
      _pinFocusNode.requestFocus();
    } catch (e) {
      debugPrint('Delete account OTP error: $e');
      if (mounted) {
        ToastService.show(
          'Failed to send verification code. Please try again.',
          type: ToastType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isSendingOtp = false);
    }
  }

  Future<void> _verifyAndDelete() async {
    final enteredOtp = _pinController.text.trim();

    if (!_isCodeSent) {
      ToastService.show(
        'Please request a verification code first',
        type: ToastType.error,
      );
      return;
    }
    if (enteredOtp != _generatedOtp) {
      ToastService.show('Invalid verification code', type: ToastType.error);
      return;
    }

    final firmId = Globals.firmDetails?.id;
    final userId = Globals.userDetails?.userId;

    if (firmId == null || firmId.isEmpty || userId == null || userId.isEmpty) {
      ToastService.show(
        'Unable to identify your firm. Please reopen the app and try again.',
        type: ToastType.error,
      );
      return;
    }

    if (!Globals.checkInternetWithToast()) return;

    // Captured before the await so we never touch context across an async gap.
    final navigator = Navigator.of(context, rootNavigator: true);

    setState(() => _isDeleting = true);

    try {
      // Signed in with Apple on iOS? Revoke that grant first (throws a String
      // if the user dismisses the Apple sheet, which abandons the deletion).
      await AuthService.revokeAppleAccessIfNeeded();

      final response = await Supabase.instance.client.functions.invoke(
        'delete_firm_all',
        body: {'firm_id': firmId, 'user_id': userId},
      );

      final data = response.data;
      if (data is Map && data['success'] == false) {
        throw Exception(data['error'] ?? 'Failed to delete account');
      }

      // The auth user is gone server-side, so the local session is dead.
      // Clear it and return to onboarding.
      try {
        await AuthService.signOut();
      } catch (e) {
        // Signing out a deleted user can fail — the session is invalid either
        // way, so this must not block the reset below.
        debugPrint('Sign out after deletion failed: $e');
      }

      Globals.userDetails = null;
      Globals.firmDetails = null;
      Globals.subscriptionDetails = null;

      // Replaces every route with no animation, which also dismisses this
      // dialog and Settings. Zero duration prevents the slide/fade that would
      // look odd after a destructive action.
      navigator.pushAndRemoveUntil(
        PageRouteBuilder(
          pageBuilder: (_, _, _) => const OnboardingPage(),
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
        ),
        (route) => false,
      );

      ToastService.show(
        'Your account and all firm data have been deleted',
        type: ToastType.success,
      );
    } on FunctionException catch (e) {
      debugPrint('delete_firm_all failed: ${e.details}');
      if (mounted) {
        setState(() => _isDeleting = false);
        final details = e.details;
        final message = details is Map && details['error'] != null
            ? details['error'].toString()
            : 'Failed to delete account. Please try again.';
        ToastService.show(message, type: ToastType.error);
      }
    } catch (e) {
      debugPrint('Delete account error: $e');
      if (mounted) {
        setState(() => _isDeleting = false);
        ToastService.show(
          'Failed to delete account: '
          '${e.toString().replaceAll('Exception: ', '')}',
          type: ToastType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return PopScope(
      canPop: !_isDeleting,
      child: AlertDialog(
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
                color: scheme.error.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.delete_forever_rounded,
                color: scheme.error,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Delete Account',
                style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: MediaQuery.of(context).size.width > 600
              ? 400
              : MediaQuery.of(context).size.width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Irreversible-action warning ──
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: scheme.error.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: scheme.error.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 18,
                      color: scheme.error,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'This permanently deletes your firm, every employee '
                        'account, all cases, invoices, documents, and uploaded '
                        'files. Your subscription ends immediately — no refund '
                        'will be issued. This action cannot be undone.',
                        style: GoogleFonts.poppins(
                          fontSize: 12,
                          height: 1.4,
                          fontWeight: FontWeight.w500,
                          color: scheme.onSurface.withValues(alpha: 0.75),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                _isCodeSent
                    ? 'Enter the 6-digit code sent to $_email to confirm.'
                    : 'Sending a verification code to $_email…',
                style: GoogleFonts.poppins(
                  fontSize: 13,
                  color: scheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
              const SizedBox(height: 16),
              CustomTextField(
                controller: _pinController,
                focusNode: _pinFocusNode,
                hintText: '6-digit PIN',
                title: '6-digit PIN',
                isOnlyNumber: true,
                isRequired: true,
                readOnly: !_isCodeSent || _isDeleting,
                minLength: 6,
                maxLength: 6,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              // ── Resend ──
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: (_busy || _countdown > 0) ? null : _sendOtp,
                  child: _isSendingOtp
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          _countdown > 0
                              ? 'Resend in ${_countdown}s'
                              : 'Resend code',
                          style: GoogleFonts.poppins(fontSize: 12),
                        ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _isDeleting ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed:
                (_busy || !_isCodeSent || _pinController.text.length != 6)
                ? null
                : _verifyAndDelete,
            style: ElevatedButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            child: _isDeleting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Verify & delete'),
          ),
        ],
      ),
    );
  }
}
