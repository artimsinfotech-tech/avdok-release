import 'package:material_ui/material_ui.dart';

import '../toast/toast_service.dart';
import 'custom_textfield.dart';
import 'send_dialog_shell.dart';
import 'send_email_dialog.dart' show EmailAttachmentFormat, EmailFormatPicker;

/// WhatsApp's brand green.
const Color kWhatsAppGreen = Color(0xFF25D366);

/// The WhatsApp logo, for every "Send via WhatsApp" button.
// Font Awesome's brand glyph (0xf232), from the font the font_awesome_flutter
// package bundles; Material Icons has no WhatsApp logo.
const IconData kWhatsAppIcon = IconData(
  0xf232,
  fontFamily: 'FontAwesomeBrands',
  fontPackage: 'font_awesome_flutter',
);

/// What the user filled in.
class WhatsAppRequest {
  final String message;

  /// Which files to attach (reports only; invoices are always PDF).
  final EmailAttachmentFormat format;

  /// False when the user switched the attachment off: text only.
  final bool includeFile;

  const WhatsAppRequest({
    required this.message,
    required this.format,
    this.includeFile = true,
  });
}

/// Shared "Send via WhatsApp" dialog for invoices and reports (Android and
/// iOS only, see `WhatsAppShare`).
///
/// One action: **Send**. The user adds an optional note, sees the message as
/// it will go out, and chooses whether the PDF goes with it (on by default).
/// Send then opens the share sheet, where they pick WhatsApp and the person
/// to send to. Nothing is sent by Avdok, so there is never a "sent" toast.
class SendWhatsAppDialog extends StatefulWidget {
  final String title;
  final List<String> infoLines;

  /// Shows the PDF / Excel / Both picker (reports).
  final bool showFormatChoice;

  /// Label of the attach switch, e.g. "Attach PDF" or "Attach report".
  final String attachLabel;

  /// The message as it will be sent for [request] (live preview).
  final String Function(WhatsAppRequest request) previewText;

  /// Opens the share sheet. Return true once it was shown.
  final Future<bool> Function(WhatsAppRequest request, Rect? shareOrigin)
  onSend;

  const SendWhatsAppDialog({
    super.key,
    this.title = 'Send via WhatsApp',
    this.infoLines = const [],
    this.showFormatChoice = false,
    this.attachLabel = 'Attach PDF',
    required this.previewText,
    required this.onSend,
  });

  static Future<bool?> show({
    required BuildContext context,
    String title = 'Send via WhatsApp',
    List<String> infoLines = const [],
    bool showFormatChoice = false,
    String attachLabel = 'Attach PDF',
    required String Function(WhatsAppRequest request) previewText,
    required Future<bool> Function(WhatsAppRequest request, Rect? shareOrigin)
    onSend,
  }) {
    return showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (_) => SendWhatsAppDialog(
        title: title,
        infoLines: infoLines,
        showFormatChoice: showFormatChoice,
        attachLabel: attachLabel,
        previewText: previewText,
        onSend: onSend,
      ),
    );
  }

  @override
  State<SendWhatsAppDialog> createState() => _SendWhatsAppDialogState();
}

class _SendWhatsAppDialogState extends State<SendWhatsAppDialog> {
  final _messageController = TextEditingController();
  EmailAttachmentFormat _format = EmailAttachmentFormat.pdf;
  bool _includeFile = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _messageController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _messageController.dispose();
    super.dispose();
  }

  WhatsAppRequest _request() => WhatsAppRequest(
    message: _messageController.text.trim(),
    format: widget.showFormatChoice ? _format : EmailAttachmentFormat.pdf,
    includeFile: _includeFile,
  );

  Future<void> _send() async {
    final box = context.findRenderObject() as RenderBox?;
    final origin = (box != null && box.hasSize)
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    final req = _request();
    setState(() => _busy = true);
    try {
      final opened = await widget.onSend(req, origin);
      if (!mounted || !opened) return;
      Navigator.of(context).pop(false);
    } catch (e) {
      debugPrint('Open WhatsApp failed: $e');
      if (mounted) {
        ToastService.show('Could not open WhatsApp', type: ToastType.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final label = tt.bodySmall?.copyWith(
      fontWeight: FontWeight.bold,
      color: cs.onSurface.withValues(alpha: 0.7),
    );

    return SendDialogShell(
      icon: const Icon(kWhatsAppIcon, color: kWhatsAppGreen, size: 24),
      accent: kWhatsAppGreen,
      title: widget.title,
      body: [
        for (final line in widget.infoLines) ...[
          Text(
            line,
            style: tt.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: cs.onSurface.withValues(alpha: 0.75),
            ),
          ),
          const SizedBox(height: 6),
        ],
        if (widget.infoLines.isNotEmpty) const SizedBox(height: 10),
        CustomTextField(
          controller: _messageController,
          title: 'Message (optional)',
          hintText: 'Add a note to include in the message',
          capitalization: TextCapitalization.sentences,
          minLines: 2,
          maxLines: 5,
          readOnly: _busy,
          fillColor: cs.primary.withValues(alpha: 0.05),
        ),
        const SizedBox(height: 16),
        Text('Message preview', style: label),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: kWhatsAppGreen.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: kWhatsAppGreen.withValues(alpha: 0.3)),
          ),
          child: Text(
            widget.previewText(_request()),
            style: tt.bodyMedium?.copyWith(height: 1.4),
          ),
        ),
        const SizedBox(height: 16),
        InkWell(
          borderRadius: BorderRadius.circular(12),
          mouseCursor: SystemMouseCursors.click,
          onTap: _busy ? null : () => setState(() => _includeFile = !_includeFile),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            decoration: BoxDecoration(
              color: _includeFile
                  ? kWhatsAppGreen.withValues(alpha: 0.08)
                  : cs.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _includeFile
                    ? kWhatsAppGreen
                    : cs.outline.withValues(alpha: 0.4),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.attach_file_rounded,
                  size: 20,
                  color: _includeFile ? kWhatsAppGreen : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.attachLabel,
                    style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                Switch(
                  value: _includeFile,
                  activeThumbColor: kWhatsAppGreen,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _includeFile = v),
                ),
              ],
            ),
          ),
        ),
        if (widget.showFormatChoice && _includeFile) ...[
          const SizedBox(height: 12),
          Text('Attach as', style: label),
          const SizedBox(height: 8),
          EmailFormatPicker(
            selected: _format,
            enabled: !_busy,
            onChanged: (f) => setState(() => _format = f),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          'Send opens WhatsApp: choose who to send it to and press Send there.',
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
      footer: SendDialogFooter(
        busy: _busy,
        onSend: _send,
        sendColor: kWhatsAppGreen,
        sendIcon: const Icon(kWhatsAppIcon, size: 18, color: Colors.white),
      ),
    );
  }
}
