import 'package:material_ui/material_ui.dart';

/// Shared frame of the "Send via ..." dialogs: a header (icon + title), a
/// scrolling body, and a footer with the action buttons, split by dividers.
class SendDialogShell extends StatelessWidget {
  final Widget icon;
  final Color accent;
  final String title;
  final List<Widget> body;

  /// Footer content, usually [SendDialogFooter] buttons.
  final Widget footer;

  const SendDialogShell({
    super.key,
    required this.icon,
    required this.accent,
    required this.title,
    required this.body,
    required this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final line = cs.outline.withValues(alpha: 0.2);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: cs.surface,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      clipBehavior: Clip.antiAlias,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 440),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: line),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: icon,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: line),
            // Body
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: body,
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: line),
            // Footer
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
              child: footer,
            ),
          ],
        ),
      ),
    );
  }
}

/// Footer row: a Cancel button and the main action button.
class SendDialogFooter extends StatelessWidget {
  final bool busy;
  final VoidCallback onSend;
  final String sendLabel;
  final Widget? sendIcon;
  final Color? sendColor;

  const SendDialogFooter({
    super.key,
    required this.busy,
    required this.onSend,
    this.sendLabel = 'Send',
    this.sendIcon,
    this.sendColor,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    // Same look as the app's other elevated buttons (theme shape, icon + label),
    // red fill with white text and icon. A caller can pass its own colour
    // (the WhatsApp dialog keeps its green).
    final color = sendColor ?? Colors.red;
    const onColor = Colors.white;
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: busy ? null : () => Navigator.of(context).pop(),
            style:
                OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  side: BorderSide(color: cs.outline.withValues(alpha: 0.3)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ).copyWith(
                  mouseCursor: WidgetStateProperty.all(
                    SystemMouseCursors.click,
                  ),
                ),
            child: Text(
              'Cancel',
              style: tt.labelLarge?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.7),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: ElevatedButton(
            onPressed: busy ? null : onSend,
            style: ElevatedButton.styleFrom(
              backgroundColor: color,
              foregroundColor: onColor,
              disabledBackgroundColor: color.withValues(alpha: 0.6),
              disabledForegroundColor: onColor,
              padding: const EdgeInsets.symmetric(vertical: 16),
              elevation: 0,
            ),
            child: busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: onColor,
                    ),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      sendIcon ?? const Icon(Icons.send_rounded, size: 16),
                      const SizedBox(width: 8),
                      Text(sendLabel),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}
