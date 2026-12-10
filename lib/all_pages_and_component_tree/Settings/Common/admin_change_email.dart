import 'dart:async';
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/message_body/change_email_body.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../services/globals.dart';

/// Admin dialog to change an employee's email via OTP verification.
///
/// Flow:
/// 1. Shows current email (read-only).
/// 2. Admin enters new email → sends OTP to the new address.
/// 3. Admin enters the 6-digit code received by the employee.
/// 4. On verify, the Supabase auth email is updated via edge function.
class AdminChangeEmailDialog {
  static void show({
    required BuildContext context,
    required String userId,
    required String employeeName,
    required String currentEmail,
    required VoidCallback onEmailUpdated,
  }) {
    final currentEmailController = TextEditingController(text: currentEmail);
    final emailController = TextEditingController();
    final pinController = TextEditingController();
    final pinFocusNode = FocusNode();
    String? generatedOtp;
    bool isSendingOtp = false;
    bool isUpdating = false;
    int countdown = 0;
    Timer? timer;
    String lastSentEmail = '';

    void handleClose(BuildContext dialogContext) {
      if (emailController.text.trim().isEmpty &&
          pinController.text.trim().isEmpty) {
        Navigator.of(dialogContext).pop();
        return;
      }
      ConfirmationDialog.show(
        context: dialogContext,
        title: 'Discard Changes?',
        message:
            'Are you sure you want to discard? All entered data will be lost.',
        confirmText: 'Discard',
        cancelText: 'Keep Editing',
        isDestructive: true,
        icon: Icons.delete_outline_rounded,
        onConfirm: () => Navigator.of(dialogContext).pop(),
      );
    }

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            final scheme = Theme.of(context).colorScheme;
            final newEmail = emailController.text.trim();
            final isEmailChanged = newEmail != lastSentEmail;
            final buttonText = (lastSentEmail.isEmpty || isEmailChanged)
                ? 'Send Code'
                : 'Resend code';
            final isCodeSent = generatedOtp != null && !isEmailChanged;

            return PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, _) {
                if (didPop) return;
                handleClose(context);
              },
              child: AlertDialog(
                insetPadding: const EdgeInsets.symmetric(horizontal: 20),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                    color: scheme.outline.withValues(alpha: 0.8),
                  ),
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
                        Icons.email_rounded,
                        color: scheme.error,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Change Email',
                      style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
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
                      Text(
                        'Change the email for $employeeName',
                        style: GoogleFonts.poppins(
                          fontSize: 13,
                          color: scheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                      const SizedBox(height: 16),
                      CustomTextField(
                        controller: currentEmailController,
                        hintText: 'Current Email',
                        title: 'Current Email',
                        readOnly: true,
                      ),
                      const SizedBox(height: 16),
                      CustomTextField(
                        controller: emailController,
                        hintText: 'New Email',
                        title: 'New Email',
                        isEmail: true,
                        isRequired: true,
                        readOnly: countdown > 0 || isSendingOtp || isUpdating,
                        onChanged: (_) => setState(() {}),
                        suffix: Padding(
                          padding: const EdgeInsets.all(4.0),
                          child: ElevatedButton(
                            onPressed: (isSendingOtp || countdown > 0)
                                ? null
                                : () async {
                                    final entered = emailController.text.trim();
                                    if (entered == currentEmail) {
                                      ToastService.show(
                                        'New email cannot be same as current email',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                    if (entered.isEmpty ||
                                        !entered.contains('@')) {
                                      ToastService.show(
                                        'Please enter a valid email address',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }

                                    setState(() => isSendingOtp = true);

                                    try {
                                      // 1. Check if the new email is already
                                      // in use in the app users table.
                                      // RPC: users is firm-scoped by RLS, so the
                                      // cross-firm uniqueness check runs server-side.
                                      final emailInUse =
                                          await Supabase.instance.client.rpc(
                                                'email_in_use',
                                                params: {'p_email': entered},
                                              )
                                              as bool;

                                      if (emailInUse) {
                                        ToastService.show(
                                          'User already exists with this email. Try a different email.',
                                          type: ToastType.error,
                                        );
                                        if (context.mounted) {
                                          setState(() => isSendingOtp = false);
                                        }
                                        return;
                                      }

                                      // 2. Check if the email already exists
                                      // in Supabase Auth.
                                      try {
                                        final authUsers = await Supabase
                                            .instance
                                            .client
                                            .auth
                                            .admin
                                            .listUsers();
                                        final emailExists = authUsers.any(
                                          (u) =>
                                              u.email?.toLowerCase() ==
                                              entered.toLowerCase(),
                                        );
                                        if (emailExists) {
                                          ToastService.show(
                                            'This email is already registered in authentication. Try a different email.',
                                            type: ToastType.error,
                                          );
                                          if (context.mounted) {
                                            setState(
                                              () => isSendingOtp = false,
                                            );
                                          }
                                          return;
                                        }
                                      } catch (_) {
                                        // If admin listUsers fails
                                        // (e.g. missing key), continue —
                                        // the edge function will catch
                                        // duplicates.
                                      }

                                      final otp =
                                          (100000 + Random().nextInt(900000))
                                              .toString();
                                      final htmlBody = changeEmailTemplate(
                                        otp: otp,
                                        employeeName: employeeName,
                                        currentEmail: currentEmail,
                                        newEmail: entered,
                                      );

                                      await Supabase.instance.client.functions
                                          .invoke(
                                            'send_email',
                                            body: {
                                              'to': entered,
                                              // One-time code: not counted toward the plan's email limit.
                                              'purpose': 'verification',
                                              'subject':
                                                  'Your Avdok verification code',
                                              'html': htmlBody,
                                            },
                                          );

                                      lastSentEmail = entered;
                                      generatedOtp = otp;
                                      countdown = 60;

                                      timer?.cancel();
                                      timer = Timer.periodic(
                                        const Duration(seconds: 1),
                                        (t) {
                                          if (context.mounted) {
                                            setState(() {
                                              if (countdown > 0) {
                                                countdown--;
                                              } else {
                                                t.cancel();
                                              }
                                            });
                                          } else {
                                            t.cancel();
                                          }
                                        },
                                      );

                                      ToastService.show(
                                        'Verification code sent to $entered',
                                        type: ToastType.success,
                                      );
                                      pinFocusNode.requestFocus();
                                    } catch (e) {
                                      ToastService.show(
                                        'Failed to send verification code. Please try again.',
                                        type: ToastType.error,
                                      );
                                      debugPrint('Email OTP error: $e');
                                    } finally {
                                      if (context.mounted) {
                                        setState(() => isSendingOtp = false);
                                      }
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            child: isSendingOtp
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text(
                                    countdown > 0
                                        ? '${countdown}s'
                                        : buttonText,
                                  ),
                          ),
                        ),
                      ),
                      if (isCodeSent) ...[
                        const SizedBox(height: 16),
                        CustomTextField(
                          controller: pinController,
                          focusNode: pinFocusNode,
                          hintText: '6-digit PIN',
                          title: '6-digit PIN',
                          isOnlyNumber: true,
                          isRequired: true,
                          readOnly: isUpdating,
                          minLength: 6,
                          maxLength: 6,
                          onChanged: (_) => setState(() {}),
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => handleClose(context),
                    child: const Text('Cancel'),
                  ),
                  ElevatedButton(
                    onPressed:
                        (isUpdating ||
                            !isCodeSent ||
                            pinController.text.length != 6)
                        ? null
                        : () async {
                            final enteredOtp = pinController.text.trim();
                            if (enteredOtp != generatedOtp) {
                              ToastService.show(
                                'Invalid verification code',
                                type: ToastType.error,
                              );
                              return;
                            }

                            if (!Globals.checkInternetWithToast()) return;

                            setState(() => isUpdating = true);

                            // Run update operation
                            final newEmail = emailController.text.trim();

                            try {
                              // Update email in Supabase Auth via edge function
                              final response = await Supabase
                                  .instance
                                  .client
                                  .functions
                                  .invoke(
                                    'update_user_email',
                                    body: {'id': userId, 'new_email': newEmail},
                                  );

                              // Check if the response indicates success
                              if (response.data != null &&
                                  response.data['success'] == false) {
                                throw Exception(
                                  response.data['error'] ??
                                      'Failed to update email',
                                );
                              }

                              // Update the global userDetails cache immediately
                              final current = Globals.userDetails;
                              if (current != null && current.userId == userId) {
                                Globals.userDetails = current.copyWith(
                                  email: newEmail,
                                );
                              }

                              // Close dialog first
                              if (context.mounted) {
                                Navigator.of(
                                  context,
                                  rootNavigator: true,
                                ).pop();
                              }

                              // Update database and show success AFTER dialog is closed
                              // This prevents realtime subscriptions from triggering rebuilds during disposal
                              Future.microtask(() async {
                                await Future.delayed(
                                  const Duration(milliseconds: 300),
                                );

                                // Update email in users table
                                try {
                                  await Supabase.instance.client
                                      .from('users')
                                      .update({'email': newEmail})
                                      .eq('user_id', userId);
                                } catch (dbError) {
                                  debugPrint('Database update error: $dbError');
                                }

                                ToastService.show(
                                  'Email updated successfully',
                                  type: ToastType.success,
                                );
                                onEmailUpdated();
                              });
                            } catch (e) {
                              debugPrint('Email update error: $e');
                              if (context.mounted) {
                                setState(() => isUpdating = false);
                                ToastService.show(
                                  'Failed to update email: ${e.toString().replaceAll('Exception: ', '')}',
                                  type: ToastType.error,
                                );
                              }
                            }
                          },
                    child: isUpdating
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Verify & change email'),
                  ),
                ],
              ),
            );
          },
        );
      },
    ).then((_) {
      timer?.cancel();
      pinFocusNode.dispose();
    });
  }
}
