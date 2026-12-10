import 'dart:async';
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/message_body/email_verifier.dart';
import '../../../../services/e2ee/e2ee_login_kdf.dart';
import '../../../Encryption/e2ee_ui.dart';
import 'login_status_tag.dart';

class CreateUserDialog {
  static void show({
    required BuildContext context,
    required ColorScheme colorScheme,
    required AppUser selectedEmp,
    String? initialEmail,
    required VoidCallback onUserCreated,
  }) {
    final emailController = TextEditingController(text: initialEmail);
    final pinController = TextEditingController();
    final pinFocusNode = FocusNode();
    // The account's starting password: the default unless the admin types
    // their own. The employee must replace it at the first sign-in.
    final customPasswordController = TextEditingController();
    bool useCustomPassword = false;
    String? generatedOtp;
    bool isSendingOtp = false;
    bool isCreating = false;
    int countdown = 0;
    Timer? timer;
    String lastSentEmail = '';

    bool checkHasChanges() {
      return emailController.text.trim() != (initialEmail ?? '') ||
          pinController.text.isNotEmpty;
    }

    void handleClose(BuildContext dialogContext) {
      if (!checkHasChanges()) {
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
                title: const Text('Create as User'),
                content: SizedBox(
                  width: MediaQuery.of(context).size.width > 600
                      ? 400
                      : MediaQuery.of(context).size.width,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CustomTextField(
                        controller: emailController,
                        hintText: 'Email',
                        title: 'Email',
                        isEmail: true,
                        isRequired: true,
                        readOnly: countdown > 0 || isSendingOtp || isCreating,
                        onChanged: (_) => setState(() {}),
                        suffix: Padding(
                          padding: const EdgeInsets.all(4.0),
                          child: ElevatedButton(
                            onPressed: (isSendingOtp || countdown > 0)
                                ? null
                                : () async {
                                    final currentEmail = emailController.text
                                        .trim();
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
                                      final htmlBody = emailVerifierTemplate(
                                        otp: otp,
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
                          readOnly: isCreating,
                          minLength: 6,
                          maxLength: 6,
                          onChanged: (_) => setState(() {}),
                        ),
                      ],
                      if (isCodeSent && pinController.text.length == 6) ...[
                        const SizedBox(height: 18),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Starting password',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(height: 6),
                        RadioGroup<bool>(
                          groupValue: useCustomPassword,
                          onChanged: (v) {
                            if (isCreating || v == null) return;
                            setState(() => useCustomPassword = v);
                          },
                          child: Column(
                            children: [
                              RadioListTile<bool>(
                                value: false,
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  'Default: ${E2eeLoginKdf.defaultPassword}',
                                ),
                              ),
                              RadioListTile<bool>(
                                value: true,
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Set a custom password'),
                              ),
                            ],
                          ),
                        ),
                        if (useCustomPassword)
                          E2eePasswordField(
                            controller: customPasswordController,
                            label: 'Starting password',
                            enabled: !isCreating,
                          ),
                        Text(
                          'They sign in with this email and password, then '
                          'must choose their own password.',
                          style: Theme.of(context).textTheme.bodySmall,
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
                        (isCreating ||
                            !isCodeSent ||
                            pinController.text.length != 6)
                        ? null
                        : () async {
                            if (pinController.text == generatedOtp) {
                              if (!Globals.checkInternetWithToast()) return;
                              final startingPassword = useCustomPassword
                                  ? customPasswordController.text
                                  : E2eeLoginKdf.defaultPassword;
                              if (startingPassword.length <
                                  E2eeLoginKdf.minPasswordLength) {
                                ToastService.show(
                                  'Use at least '
                                  '${E2eeLoginKdf.minPasswordLength} '
                                  'characters for the password.',
                                  type: ToastType.error,
                                );
                                return;
                              }
                              setState(() => isCreating = true);
                              try {
                                // The account starts with the chosen
                                // password (changed at the first sign-in);
                                // the server only receives its derived
                                // login secret.
                                final starting = await E2eeLoginKdf.derive(
                                  emailController.text.trim(),
                                  startingPassword,
                                );
                                final response = await Supabase
                                    .instance
                                    .client
                                    .functions
                                    .invoke(
                                      'create_user',
                                      body: {
                                        'email': emailController.text.trim(),
                                        'login_secret': starting.loginSecret,
                                      },
                                    );

                                if (response.status != 200) {
                                  throw Exception(
                                    response.data['error'] ??
                                        'Failed to create user account',
                                  );
                                }

                                final returnedUserId = response.data['user_id'];
                                LoginStatusTag.invalidate();

                                final syncOp = SyncOp(
                                  tableName: 'users',
                                  type: SyncType.update,
                                  data: {
                                    'id': selectedEmp.id,
                                    'user_id': returnedUserId,
                                    'email': emailController.text.trim(),
                                    'user': true,
                                    'email_verified_for_emp': true,
                                  },
                                  description:
                                      'Promoted employee to user: ${selectedEmp.name}',
                                );

                                await LocalToCloud.syncData(
                                  ops: [syncOp],
                                  onPop: () {
                                    Navigator.pop(
                                      context,
                                      emailController.text.trim(),
                                    );
                                    onUserCreated();
                                    ToastService.show(
                                      useCustomPassword
                                          ? 'User created. They sign in with '
                                                'this email and the password '
                                                'you set, then choose their own.'
                                          : 'User created. They sign in with '
                                                'this email and the password '
                                                '${E2eeLoginKdf.defaultPassword}, '
                                                'then choose their own.',
                                      type: ToastType.success,
                                    );
                                  },
                                );
                              } catch (e) {
                                ToastService.show(
                                  'Error: ${e.toString()}',
                                  type: ToastType.error,
                                );
                              } finally {
                                if (context.mounted) {
                                  setState(() => isCreating = false);
                                }
                              }
                            } else {
                              ToastService.show(
                                'Invalid PIN. Please try again.',
                                type: ToastType.error,
                              );
                            }
                          },
                    child: isCreating
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Verify & Create User'),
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
