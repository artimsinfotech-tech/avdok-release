import 'dart:async';
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/message_body/change_email_body.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../services/globals.dart';

class UpdateUserEmailDialog {
  static void show({
    required BuildContext context,
    required ColorScheme colorScheme,
    required AppUser selectedEmp,
    String? initialEmail,
    required VoidCallback onEmailUpdated,
  }) {
    final currentEmailController = TextEditingController(
      text: selectedEmp.email,
    );
    final emailController = TextEditingController(text: '');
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
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            final email = emailController.text.trim();
            final isEmailChanged = email != lastSentEmail;
            final buttonText = (lastSentEmail.isEmpty || isEmailChanged)
                ? 'Send Code'
                : 'Resend code';
            final isCodeSent = generatedOtp != null && !isEmailChanged;

            return PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, result) {
                if (didPop) return;
                handleClose(context);
              },
              child: AlertDialog(
                insetPadding: const EdgeInsets.symmetric(horizontal: 20),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                    color: colorScheme.outline.withValues(alpha: 0.8),
                  ),
                ),
                title: const Text('Change Email'),
                content: SizedBox(
                  width: MediaQuery.of(context).size.width > 600
                      ? 400
                      : MediaQuery.of(context).size.width,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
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
                                    final currentEmail = emailController.text
                                        .trim();
                                    if (currentEmail == selectedEmp.email) {
                                      ToastService.show(
                                        'New email cannot be same as current email',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }

                                    if (currentEmail.isEmpty ||
                                        !currentEmail.contains('@')) {
                                      ToastService.show(
                                        'Please enter a valid email address',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }

                                    setState(() {
                                      isSendingOtp = true;
                                    });

                                    try {
                                      // Optional: Check if the new email is already in use by another USER
                                      // RPC: users is firm-scoped by RLS, so the
                                      // cross-firm uniqueness check runs server-side.
                                      final emailInUse =
                                          await Supabase.instance.client.rpc(
                                                'email_in_use',
                                                params: {
                                                  'p_email': currentEmail,
                                                },
                                              )
                                              as bool;

                                      if (emailInUse) {
                                        ToastService.show(
                                          'User already exists with this email. Try with a different email.',
                                          type: ToastType.error,
                                        );
                                        if (context.mounted) {
                                          setState(() {
                                            isSendingOtp = false;
                                          });
                                        }
                                        return;
                                      }

                                      final otp =
                                          (100000 + Random().nextInt(900000))
                                              .toString();
                                      final htmlBody = changeEmailTemplate(
                                        otp: otp,
                                        employeeName:
                                            selectedEmp.name ?? 'Employee',
                                        currentEmail: selectedEmp.email ?? '',
                                        newEmail: currentEmail,
                                      );

                                      await Supabase.instance.client.functions
                                          .invoke(
                                            'send_email',
                                            body: {
                                              'to': currentEmail,
                                              // One-time code: not counted toward the plan's email limit.
                                              'purpose': 'verification',
                                              'subject':
                                                  'Your Avdok verification code',
                                              'html': htmlBody,
                                            },
                                          );

                                      lastSentEmail = currentEmail;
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
                                        'Verification code sent to $currentEmail',
                                        type: ToastType.success,
                                      );
                                      pinFocusNode.requestFocus();
                                    } catch (e) {
                                      ToastService.show(
                                        'Failed to send verification code. Please try again.',
                                        type: ToastType.error,
                                      );
                                      debugPrint('Email sending error: $e');
                                    } finally {
                                      if (context.mounted) {
                                        setState(() {
                                          isSendingOtp = false;
                                        });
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

                            setState(() {
                              isUpdating = true;
                            });

                            try {
                              // 1. Call Edge Function to update email in Supabase Auth
                              final newEmail = emailController.text.trim();
                              await Supabase.instance.client.functions.invoke(
                                'update_user_email',
                                body: {
                                  'id': selectedEmp.userId,
                                  'new_email': newEmail,
                                },
                              );

                              // 2. Sync local database with the new email
                              if (context.mounted) {
                                await LocalToCloud.syncData(
                                  context: context,
                                  ops: [
                                    SyncOp(
                                      tableName: 'users',
                                      type: SyncType.update,
                                      data: {
                                        'id': selectedEmp.id,
                                        'email': newEmail,
                                      },
                                      description:
                                          'Updated email for employee: ${selectedEmp.name} to $newEmail',
                                    ),
                                  ],
                                  onPop: () {
                                    Navigator.pop(context);
                                    onEmailUpdated();
                                    ToastService.show(
                                      'Email updated successfully',
                                      type: ToastType.success,
                                    );
                                  },
                                );
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ToastService.show(
                                  'Failed to update email: $e',
                                  type: ToastType.error,
                                );
                              }
                            } finally {
                              if (context.mounted) {
                                setState(() {
                                  isUpdating = false;
                                });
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
    ).then((val) {
      timer?.cancel();
      pinFocusNode.dispose();
    });
  }
}
