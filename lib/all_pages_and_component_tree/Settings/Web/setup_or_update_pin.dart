import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/message_body/pin_otp_body.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../services/globals.dart';
import '../../../services/pin_service.dart';

/// Dialog to setup or update user's PIN via OTP verification.
///
/// Flow:
/// 1. User enters new 4-digit PIN.
/// 2. OTP is sent to user's email for verification.
/// 3. User enters the 6-digit OTP code.
/// 4. On verify, the PIN is securely stored.
class SetupOrUpdatePinDialog {
  static void show({
    required BuildContext context,
    required String userId,
    required String userEmail,
    required bool isUpdateMode,
    required VoidCallback onPinUpdated,
  }) {
    final pinController = TextEditingController();
    final confirmPinController = TextEditingController();
    final otpController = TextEditingController();
    final pinFocusNode = FocusNode();
    final otpFocusNode = FocusNode();
    bool isSendingOtp = false;
    bool isUpdating = false;
    int countdown = 0;
    Timer? timer;
    bool otpSent = false;
    bool isPinVisible = false;
    bool isConfirmPinVisible = false;

    String? recipientEmail() {
      // The PIN belongs to the signed-in account, so Supabase Auth is the
      // canonical source. Profile data can be stale after an email change.
      final candidates = [
        Supabase.instance.client.auth.currentUser?.email,
        userEmail,
        Globals.userDetails?.email,
      ];

      for (final candidate in candidates) {
        final email = candidate?.trim() ?? '';
        if (email.isNotEmpty && email.contains('@')) return email;
      }

      ToastService.show(
        'Your account does not have a valid email address.',
        type: ToastType.error,
      );
      return null;
    }

    String buildPinOtpEmail(String otp) {
      return isUpdateMode
          ? pinUpdateOtpTemplate(otp: otp)
          : pinSetupOtpTemplate(otp: otp);
    }

    Future<PinActionResult> sendCode() => PinService.requestOtp(
      purpose: 'set',
      subject: 'Your Avdok PIN verification code',
      html: buildPinOtpEmail(PinService.otpPlaceholder),
    );

    void handleClose(BuildContext dialogContext) {
      if (pinController.text.trim().isEmpty &&
          confirmPinController.text.trim().isEmpty &&
          otpController.text.trim().isEmpty) {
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

    bool validatePin(String pin) {
      if (pin.length != 4) {
        ToastService.show('PIN must be 4 digits', type: ToastType.error);
        return false;
      }
      if (pin == '1234' || pin == '0000' || pin == '1111' || pin == '4321') {
        ToastService.show(
          'Please choose a stronger PIN',
          type: ToastType.error,
        );
        return false;
      }
      return true;
    }

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setState) {
            final scheme = Theme.of(context).colorScheme;
            final pin = pinController.text.trim();
            final confirmPin = confirmPinController.text.trim();
            final pinsMatch = pin == confirmPin && pin.length == 4;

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
                        color: scheme.tertiary.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isUpdateMode
                            ? Icons.edit_rounded
                            : Icons.lock_outline_rounded,
                        color: scheme.tertiary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      isUpdateMode ? 'Change PIN' : 'Setup PIN',
                      style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
                    ),
                    const Spacer(),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => handleClose(context),
                      icon: Icon(
                        Icons.close_rounded,
                        color: scheme.onSurface.withValues(alpha: 0.6),
                        size: 22,
                      ),
                    ),
                  ],
                ),
                content: SizedBox(
                  width: MediaQuery.of(context).size.width > 600
                      ? 400
                      : MediaQuery.of(context).size.width,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isUpdateMode
                              ? 'Enter a new 4-digit PIN'
                              : 'Create a 4-digit PIN to secure your account',
                          style: GoogleFonts.poppins(
                            fontSize: 13,
                            color: scheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                        const SizedBox(height: 16),
                        // New PIN field
                        CustomTextField(
                          controller: pinController,
                          focusNode: pinFocusNode,
                          hintText: 'New PIN (4 digits)',
                          title: 'New PIN',
                          isOnlyNumber: true,
                          isRequired: true,
                          readOnly: otpSent || isSendingOtp || isUpdating,
                          minLength: 4,
                          maxLength: 4,
                          obscureText: !isPinVisible,
                          onChanged: (_) => setState(() {}),
                          suffix: GestureDetector(
                            onTap: () =>
                                setState(() => isPinVisible = !isPinVisible),
                            child: Padding(
                              padding: const EdgeInsets.only(right: 8.0),
                              child: Icon(
                                isPinVisible
                                    ? Icons.visibility_off_rounded
                                    : Icons.visibility_rounded,
                                size: 20,
                                color: scheme.onSurface.withValues(alpha: 0.5),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        // Confirm PIN field
                        CustomTextField(
                          controller: confirmPinController,
                          hintText: 'Confirm PIN',
                          title: 'Confirm PIN',
                          isOnlyNumber: true,
                          isRequired: true,
                          readOnly: otpSent || isSendingOtp || isUpdating,
                          minLength: 4,
                          maxLength: 4,
                          obscureText: !isConfirmPinVisible,
                          onChanged: (_) => setState(() {}),
                          suffix: GestureDetector(
                            onTap: () => setState(
                              () => isConfirmPinVisible = !isConfirmPinVisible,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.only(right: 8.0),
                              child: Icon(
                                isConfirmPinVisible
                                    ? Icons.visibility_off_rounded
                                    : Icons.visibility_rounded,
                                size: 20,
                                color: scheme.onSurface.withValues(alpha: 0.5),
                              ),
                            ),
                          ),
                        ),
                        if (!otpSent) ...[
                          const SizedBox(height: 24),
                          // Send OTP button
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: (isSendingOtp || !pinsMatch)
                                  ? null
                                  : () async {
                                      if (!Globals.checkInternetWithToast()) {
                                        return;
                                      }
                                      if (!validatePin(pin)) return;
                                      final email = recipientEmail();
                                      if (email == null) return;

                                      setState(() => isSendingOtp = true);

                                      try {
                                        // The server creates the code and
                                        // emails it; the app never sees it.
                                        final sent = await sendCode();
                                        if (!sent.ok) {
                                          ToastService.show(
                                            sent.message ??
                                                'Failed to send verification code. Please try again.',
                                            type: ToastType.error,
                                          );
                                          return;
                                        }

                                        if (!context.mounted) return;

                                        otpSent = true;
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
                                          'Verification code sent to $email',
                                          type: ToastType.success,
                                        );
                                        otpFocusNode.requestFocus();
                                      } catch (e) {
                                        ToastService.show(
                                          'Failed to send verification code. Please try again.',
                                          type: ToastType.error,
                                        );
                                        debugPrint('PIN OTP error: $e');
                                      } finally {
                                        if (context.mounted) {
                                          setState(() => isSendingOtp = false);
                                        }
                                      }
                                    },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: scheme.tertiary,
                                foregroundColor: scheme.onTertiary,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: isSendingOtp
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(
                                      pinsMatch
                                          ? 'Send Verification Code'
                                          : 'Enter matching PINs',
                                      style: GoogleFonts.poppins(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                        if (otpSent) ...[
                          const SizedBox(height: 16),
                          // Info text about verification code
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: scheme.primary.withValues(alpha: 0.2),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.info_outline_rounded,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'A verification code has been sent to your logged-in email address',
                                    style: GoogleFonts.poppins(
                                      fontSize: 12,
                                      color: scheme.primary,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          // OTP verification field
                          CustomTextField(
                            controller: otpController,
                            focusNode: otpFocusNode,
                            hintText: '6-digit OTP',
                            title: 'Verification Code',
                            isOnlyNumber: true,
                            isRequired: true,
                            readOnly: isUpdating,
                            minLength: 6,
                            maxLength: 6,
                            onChanged: (_) => setState(() {}),
                            suffix: Padding(
                              padding: const EdgeInsets.all(4.0),
                              child: TextButton(
                                onPressed: (countdown > 0 || isSendingOtp)
                                    ? null
                                    : () async {
                                        if (!Globals.checkInternetWithToast()) {
                                          return;
                                        }
                                        // Resend OTP
                                        final email = recipientEmail();
                                        if (email == null) return;
                                        setState(() => isSendingOtp = true);

                                        try {
                                          final sent = await sendCode();
                                          if (!sent.ok) {
                                            ToastService.show(
                                              sent.message ??
                                                  'Failed to resend code',
                                              type: ToastType.error,
                                            );
                                            return;
                                          }

                                          if (!context.mounted) return;

                                          countdown = 60;
                                          otpController.clear();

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
                                            'Verification code resent',
                                            type: ToastType.success,
                                          );
                                        } catch (e) {
                                          ToastService.show(
                                            'Failed to resend code',
                                            type: ToastType.error,
                                          );
                                          debugPrint(
                                            'PIN OTP resend error: $e',
                                          );
                                        } finally {
                                          if (context.mounted) {
                                            setState(
                                              () => isSendingOtp = false,
                                            );
                                          }
                                        }
                                      },
                                child: Text(
                                  countdown > 0 ? '${countdown}s' : 'Resend',
                                  style: GoogleFonts.poppins(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          // Verify and save button
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed:
                                  (isUpdating || otpController.text.length != 6)
                                  ? null
                                  : () async {
                                      final enteredOtp = otpController.text
                                          .trim();

                                      if (!Globals.checkInternetWithToast()) {
                                        return;
                                      }

                                      setState(() => isUpdating = true);

                                      try {
                                        // The server checks the emailed code,
                                        // stores only a hash of the PIN and
                                        // sets the default 15-minute timeout.
                                        final result = await PinService.setPin(
                                          userId: userId,
                                          pin: pin,
                                          otp: enteredOtp,
                                        );
                                        if (!result.ok) {
                                          if (context.mounted) {
                                            setState(() => isUpdating = false);
                                          }
                                          ToastService.show(
                                            result.message ??
                                                'Failed to ${isUpdateMode ? 'update' : 'setup'} PIN',
                                            type: ToastType.error,
                                          );
                                          return;
                                        }

                                        // Close dialog
                                        if (context.mounted) {
                                          Navigator.of(
                                            context,
                                            rootNavigator: true,
                                          ).pop();
                                        }

                                        // Show success message after dialog closes
                                        Future.microtask(() {
                                          ToastService.show(
                                            isUpdateMode
                                                ? 'PIN updated successfully'
                                                : 'PIN setup complete',
                                            type: ToastType.success,
                                          );
                                          onPinUpdated();
                                        });
                                      } catch (e) {
                                        debugPrint('PIN update error: $e');
                                        if (context.mounted) {
                                          setState(() => isUpdating = false);
                                          ToastService.show(
                                            'Failed to ${isUpdateMode ? 'update' : 'setup'} PIN',
                                            type: ToastType.error,
                                          );
                                        }
                                      }
                                    },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: scheme.tertiary,
                                foregroundColor: scheme.onTertiary,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: isUpdating
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(
                                      'Verify & ${isUpdateMode ? 'Update' : 'Save'} PIN',
                                      style: GoogleFonts.poppins(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    ).then((_) {
      timer?.cancel();
      pinController.dispose();
      confirmPinController.dispose();
      otpController.dispose();
      pinFocusNode.dispose();
      otpFocusNode.dispose();
    });
  }
}

/// Requires an email OTP before clearing the current user's PIN and timeout.
class PinRemovalVerificationDialog {
  static void show({
    required BuildContext context,
    required String userId,
    required String userEmail,
    required VoidCallback onPinRemoved,
  }) {
    final otpController = TextEditingController();
    final otpFocusNode = FocusNode();
    Timer? timer;
    bool codeSent = false;
    int countdown = 0;
    bool isSendingOtp = false;
    bool isRemoving = false;

    String? recipientEmail() {
      final candidates = [
        Supabase.instance.client.auth.currentUser?.email,
        userEmail,
        Globals.userDetails?.email,
      ];

      for (final candidate in candidates) {
        final email = candidate?.trim() ?? '';
        if (email.isNotEmpty && email.contains('@')) return email;
      }

      ToastService.show(
        'Your account does not have a valid email address.',
        type: ToastType.error,
      );
      return null;
    }

    void startCountdown(BuildContext dialogContext, StateSetter setState) {
      countdown = 60;
      timer?.cancel();
      timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!dialogContext.mounted) {
          timer.cancel();
          return;
        }
        setState(() {
          if (countdown > 0) {
            countdown--;
          } else {
            timer.cancel();
          }
        });
      });
    }

    Future<void> sendOtp(
      BuildContext dialogContext,
      StateSetter setState,
    ) async {
      if (!Globals.checkInternetWithToast()) return;
      final email = recipientEmail();
      if (email == null) return;

      setState(() => isSendingOtp = true);
      try {
        // The server creates the code and emails it; the app never sees it.
        final sent = await PinService.requestOtp(
          purpose: 'remove',
          subject: 'Confirm removal of your Avdok PIN',
          html: pinRemoveOtpTemplate(otp: PinService.otpPlaceholder),
        );
        if (!sent.ok) {
          ToastService.show(
            sent.message ??
                'Failed to send verification code. Please try again.',
            type: ToastType.error,
          );
          return;
        }

        if (!dialogContext.mounted) return;

        codeSent = true;
        otpController.clear();
        startCountdown(dialogContext, setState);
        ToastService.show(
          'Verification code sent to $email',
          type: ToastType.success,
        );
        otpFocusNode.requestFocus();
      } catch (e) {
        debugPrint('PIN removal OTP error: $e');
        ToastService.show(
          'Failed to send verification code. Please try again.',
          type: ToastType.error,
        );
      } finally {
        if (dialogContext.mounted) {
          setState(() => isSendingOtp = false);
        }
      }
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) {
          final scheme = Theme.of(context).colorScheme;
          final isCodeSent = codeSent;
          final canRemove =
              isCodeSent &&
              otpController.text.trim().length == 6 &&
              !isRemoving;

          return PopScope(
            canPop: !isSendingOtp && !isRemoving,
            child: AlertDialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 20),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: scheme.error.withValues(alpha: 0.5)),
              ),
              title: Row(
                children: [
                  Icon(Icons.lock_open_rounded, color: scheme.error),
                  const SizedBox(width: 12),
                  Text(
                    'Verify PIN Removal',
                    style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: isSendingOtp || isRemoving
                        ? null
                        : () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      color: scheme.onSurface.withValues(alpha: 0.6),
                      size: 22,
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'We will email a verification code to your logged-in email address before removing PIN protection.',
                      style: GoogleFonts.poppins(
                        fontSize: 13,
                        color: scheme.onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (!isCodeSent)
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: isSendingOtp
                              ? null
                              : () => sendOtp(context, setState),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: scheme.error,
                            foregroundColor: scheme.onError,
                          ),
                          child: isSendingOtp
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Send Verification Code'),
                        ),
                      )
                    else ...[
                      CustomTextField(
                        controller: otpController,
                        focusNode: otpFocusNode,
                        hintText: '6-digit OTP',
                        title: 'Verification Code',
                        isOnlyNumber: true,
                        isRequired: true,
                        readOnly: isRemoving,
                        minLength: 6,
                        maxLength: 6,
                        onChanged: (_) => setState(() {}),
                        suffix: TextButton(
                          onPressed: countdown > 0 || isSendingOtp
                              ? null
                              : () => sendOtp(context, setState),
                          child: Text(
                            countdown > 0 ? '${countdown}s' : 'Resend',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                if (isCodeSent)
                  ElevatedButton(
                    onPressed: !canRemove
                        ? null
                        : () async {
                            if (!Globals.checkInternetWithToast()) return;

                            setState(() => isRemoving = true);
                            try {
                              // The server checks the emailed code, then
                              // removes the PIN and the screen timeout.
                              final result = await PinService.removePin(
                                userId: userId,
                                otp: otpController.text.trim(),
                              );
                              if (!result.ok) {
                                if (context.mounted) {
                                  setState(() => isRemoving = false);
                                }
                                ToastService.show(
                                  result.message ?? 'Failed to remove PIN',
                                  type: ToastType.error,
                                );
                                return;
                              }

                              if (!context.mounted) return;

                              Navigator.of(context, rootNavigator: true).pop();
                              ToastService.show(
                                'PIN removed successfully',
                                type: ToastType.success,
                              );
                              onPinRemoved();
                            } catch (e) {
                              debugPrint('Failed to remove PIN: $e');
                              if (context.mounted) {
                                setState(() => isRemoving = false);
                              }
                              ToastService.show(
                                'Failed to remove PIN',
                                type: ToastType.error,
                              );
                            }
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: scheme.error,
                      foregroundColor: scheme.onError,
                    ),
                    child: isRemoving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Verify & Remove'),
                  ),
              ],
            ),
          );
        },
      ),
    ).whenComplete(() {
      timer?.cancel();
      otpController.dispose();
      otpFocusNode.dispose();
    });
  }
}
