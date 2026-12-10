import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../functions/email_recipient_memory.dart';
import '../functions/mail_app_share.dart';
import '../toast/toast_service.dart';
import 'custom_textfield.dart';
import 'send_dialog_shell.dart';

/// Which files to attach. Only offered where both exist (Reports).
enum EmailAttachmentFormat { pdf, excel, both }

extension EmailAttachmentFormatX on EmailAttachmentFormat {
  bool get includesPdf => this != EmailAttachmentFormat.excel;
  bool get includesExcel => this != EmailAttachmentFormat.pdf;
}

/// What the user filled in.
class SendEmailRequest {
  final String email;
  final String message;
  final EmailAttachmentFormat format;

  /// The user asked for the PDF to be signed with their DSC token.
  final bool digitallySign;

  const SendEmailRequest({
    required this.email,
    required this.message,
    required this.format,
    this.digitallySign = false,
  });
}

/// Shared "Send via Email" dialog used by invoices and reports.
///
/// The address is prefilled with the one last used for [rememberScope]
/// (see [EmailRecipientMemory]) or, failing that, [defaultEmail]. After a
/// successful send the address is remembered for next time.
class SendEmailDialog extends StatefulWidget {
  final String title;
  final List<String> infoLines;
  final String rememberScope;
  final String? defaultEmail;

  /// Shows the PDF / Excel / Both picker. Off for invoices (always PDF).
  final bool showFormatChoice;
  final String successMessagePrefix;

  /// Shows a "Digitally sign the PDF" switch (DSC token, desktop admins).
  final bool showDigitalSignatureOption;

  /// Success toast prefix when the PDF was digitally signed.
  final String? signedSuccessMessagePrefix;

  /// Does the work. Return true when the email went out, false when it
  /// failed, null when it was cancelled (the dialog stays open, no toast).
  final Future<bool?> Function(SendEmailRequest request) onSend;

  /// Optional "Send from my own email" action: opens the user's mail app
  /// (Android / iOS) with everything prefilled. Return true once it opened.
  /// The extra button only shows when this is given and [MailAppShare]
  /// supports the platform.
  final Future<bool> Function(SendEmailRequest request, Rect? shareOrigin)?
  onOpenMailApp;

  const SendEmailDialog({
    super.key,
    this.title = 'Send via Email',
    this.infoLines = const [],
    required this.rememberScope,
    this.defaultEmail,
    this.showFormatChoice = false,
    this.successMessagePrefix = 'Email sent',
    this.showDigitalSignatureOption = false,
    this.signedSuccessMessagePrefix,
    required this.onSend,
    this.onOpenMailApp,
  });

  static Future<bool?> show({
    required BuildContext context,
    String title = 'Send via Email',
    List<String> infoLines = const [],
    required String rememberScope,
    String? defaultEmail,
    bool showFormatChoice = false,
    String successMessagePrefix = 'Email sent',
    bool showDigitalSignatureOption = false,
    String? signedSuccessMessagePrefix,
    required Future<bool?> Function(SendEmailRequest request) onSend,
    Future<bool> Function(SendEmailRequest request, Rect? shareOrigin)?
    onOpenMailApp,
  }) {
    return showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (_) => SendEmailDialog(
        title: title,
        infoLines: infoLines,
        rememberScope: rememberScope,
        defaultEmail: defaultEmail,
        showFormatChoice: showFormatChoice,
        successMessagePrefix: successMessagePrefix,
        showDigitalSignatureOption: showDigitalSignatureOption,
        signedSuccessMessagePrefix: signedSuccessMessagePrefix,
        onSend: onSend,
        onOpenMailApp: onOpenMailApp,
      ),
    );
  }

  @override
  State<SendEmailDialog> createState() => _SendEmailDialogState();
}

class _SendEmailDialogState extends State<SendEmailDialog> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _messageController = TextEditingController();
  EmailAttachmentFormat _format = EmailAttachmentFormat.pdf;
  bool _userEditedEmail = false;
  bool _isSending = false;
  bool _digitallySign = false;

  @override
  void initState() {
    super.initState();
    _emailController.text = widget.defaultEmail?.trim() ?? '';
    _recallEmail();
  }

  Future<void> _recallEmail() async {
    final remembered = await EmailRecipientMemory.recall(widget.rememberScope);
    if (!mounted || remembered == null || _userEditedEmail) return;
    setState(() => _emailController.text = remembered);
  }

  @override
  void dispose() {
    _emailController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _handleSend() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final email = _emailController.text.trim();

    setState(() => _isSending = true);
    try {
      final signed = widget.showDigitalSignatureOption && _digitallySign;
      final ok = await widget.onSend(
        SendEmailRequest(
          email: email,
          message: _messageController.text.trim(),
          format: widget.showFormatChoice ? _format : EmailAttachmentFormat.pdf,
          digitallySign: signed,
        ),
      );
      if (!mounted || ok == null) return;
      if (ok) {
        // Saved in the background; the dialog closes right away.
        unawaited(
          EmailRecipientMemory.remember(
            widget.rememberScope,
            email,
            defaultEmail: widget.defaultEmail,
          ),
        );
        final prefix = signed
            ? widget.signedSuccessMessagePrefix ?? widget.successMessagePrefix
            : widget.successMessagePrefix;
        ToastService.show('$prefix to $email', type: ToastType.success);
        if (mounted) Navigator.of(context).pop(true);
      } else {
        ToastService.show('Failed to send email', type: ToastType.error);
      }
    } catch (e) {
      debugPrint('Send email failed: $e');
      if (mounted) {
        ToastService.show('Error sending email: $e', type: ToastType.error);
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  /// Opens the user's own mail app with the mail prefilled. Nothing is sent
  /// by Avdok, so no "sent" toast and no status.
  Future<void> _handleOpenMailApp() async {
    final open = widget.onOpenMailApp;
    if (open == null) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final email = _emailController.text.trim();

    final box = context.findRenderObject() as RenderBox?;
    final origin = (box != null && box.hasSize)
        ? box.localToGlobal(Offset.zero) & box.size
        : null;

    setState(() => _isSending = true);
    try {
      final opened = await open(
        SendEmailRequest(
          email: email,
          message: _messageController.text.trim(),
          format: widget.showFormatChoice ? _format : EmailAttachmentFormat.pdf,
        ),
        origin,
      );
      if (!mounted || !opened) return;
      unawaited(
        EmailRecipientMemory.remember(
          widget.rememberScope,
          email,
          defaultEmail: widget.defaultEmail,
        ),
      );
      Navigator.of(context).pop(false);
    } catch (e) {
      debugPrint('Open mail app failed: $e');
      if (mounted) {
        ToastService.show(
          'Could not open the email app',
          type: ToastType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Form(
      key: _formKey,
      child: SendDialogShell(
        icon: Icon(Icons.email_rounded, color: colorScheme.primary, size: 24),
        accent: colorScheme.primary,
        title: widget.title,
        body: [
          for (final line in widget.infoLines) ...[
            Text(
              line,
              style: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface.withValues(alpha: 0.75),
              ),
            ),
            const SizedBox(height: 6),
          ],
          if (widget.infoLines.isNotEmpty) const SizedBox(height: 10),
          CustomTextField(
            controller: _emailController,
            title: 'Email Address',
            hintText: 'Enter email address',
            validate: true,
            isRequired: true,
            isEmail: true,
            readOnly: _isSending,
            onChanged: (_) => _userEditedEmail = true,
            fillColor: colorScheme.primary.withValues(alpha: 0.05),
          ),
          if (widget.showFormatChoice) ...[
            const SizedBox(height: 16),
            Text(
              'Attach as',
              style: textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 8),
            EmailFormatPicker(
              selected: _format,
              enabled: !_isSending,
              onChanged: (f) => setState(() => _format = f),
            ),
          ],
          if (widget.showDigitalSignatureOption) ...[
            const SizedBox(height: 12),
            _DigitalSignatureToggle(
              value: _digitallySign,
              enabled: !_isSending,
              onChanged: (v) => setState(() => _digitallySign = v),
            ),
          ],
          const SizedBox(height: 16),
          CustomTextField(
            controller: _messageController,
            title: 'Message (optional)',
            hintText: 'Add a note to include in the email',
            capitalization: TextCapitalization.sentences,
            minLines: 3,
            maxLines: 6,
            readOnly: _isSending,
            fillColor: colorScheme.primary.withValues(alpha: 0.05),
          ),
        ],
        footer: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.onOpenMailApp != null && MailAppShare.isSupported) ...[
              OutlinedButton.icon(
                onPressed: _isSending ? null : _handleOpenMailApp,
                icon: const Icon(Icons.outbox_rounded, size: 18),
                label: const Text('Send from my email app'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  foregroundColor: colorScheme.primary,
                  side: BorderSide(
                    color: colorScheme.primary.withValues(alpha: 0.5),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            SendDialogFooter(
              busy: _isSending,
              onSend: _handleSend,
              sendLabel: widget.showDigitalSignatureOption && _digitallySign
                  ? 'Sign & Send'
                  : 'Send',
            ),
          ],
        ),
      ),
    );
  }
}

class _DigitalSignatureToggle extends StatelessWidget {
  final bool value;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  const _DigitalSignatureToggle({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: enabled ? () => onChanged(!value) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          decoration: BoxDecoration(
            color: value ? cs.primary.withValues(alpha: 0.08) : cs.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: value ? cs.primary : cs.outline.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.verified_user_rounded,
                size: 20,
                color: value ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Digitally sign the PDF',
                      style: tt.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Signs with your DSC USB token before sending',
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Switch(value: value, onChanged: enabled ? onChanged : null),
            ],
          ),
        ),
      ),
    );
  }
}

class EmailFormatPicker extends StatelessWidget {
  final EmailAttachmentFormat selected;
  final bool enabled;
  final ValueChanged<EmailAttachmentFormat> onChanged;

  const EmailFormatPicker({
    super.key,
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const items = [
      (EmailAttachmentFormat.pdf, 'PDF', Icons.picture_as_pdf_rounded),
      (EmailAttachmentFormat.excel, 'Excel', Icons.table_view_rounded),
      (EmailAttachmentFormat.both, 'Both', Icons.library_books_rounded),
    ];

    return Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: MouseRegion(
              cursor: enabled
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.basic,
              child: GestureDetector(
                onTap: enabled ? () => onChanged(items[i].$1) : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: selected == items[i].$1
                        ? cs.primary.withValues(alpha: 0.12)
                        : cs.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: selected == items[i].$1
                          ? cs.primary
                          : cs.outline.withValues(alpha: 0.5),
                      width: selected == items[i].$1 ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        items[i].$3,
                        size: 16,
                        color: selected == items[i].$1
                            ? cs.primary
                            : cs.onSurface.withValues(alpha: 0.6),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        items[i].$2,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: selected == items[i].$1
                              ? cs.primary
                              : cs.onSurface.withValues(alpha: 0.75),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
