import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../Global/functions/save_file.dart';
import '../../services/e2ee/e2ee_login_kdf.dart';
import '../../services/globals.dart';

/// Shared pieces of the end-to-end encryption screens.

/// The signed-in user's auth id and firm id; throws when either is missing.
({String uid, String firmId}) e2eeIds() {
  final uid = Supabase.instance.client.auth.currentUser?.id;
  final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
  if (uid == null || firmId == null) {
    throw StateError('Please sign in again.');
  }
  return (uid: uid, firmId: firmId);
}

/// Error text for a new password and its confirmation, or null when fine.
String? e2eeNewPasswordError(String password, String confirm) =>
    E2eeLoginKdf.newPasswordError(password, confirm);

/// A readable message for [e] (exceptions of the encryption layer already
/// read well).
String e2eeErrorText(Object e) {
  if (e is PostgrestException) return e.message;
  final s = e.toString();
  return s.startsWith('Bad state: ') ? s.substring(11) : s;
}

/// A dialog with a header (icon + title), a scrolling body and a footer
/// (a short note on the left, the buttons on the right). Never wider than
/// 420 px, so it stays a card on desktop and the web.
class E2eeDialogFrame extends StatelessWidget {
  const E2eeDialogFrame({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    required this.actions,
    this.destructive = false,
    this.footerNote = 'End-to-end encrypted',
  });

  final IconData icon;
  final String title;
  final Widget body;

  /// Footer buttons, left to right.
  final List<Widget> actions;

  /// Red icon (Terminate, Pause).
  final bool destructive;

  /// Small text at the footer's left; hidden on narrow screens.
  final String? footerNote;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = destructive ? scheme.error : scheme.primary;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      backgroundColor: scheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outline.withValues(alpha: 0.8)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              color: accent.withValues(alpha: 0.07),
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icon, color: accent, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      style: GoogleFonts.poppins(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              color: scheme.outline.withValues(alpha: 0.5),
            ),
            // Body
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                child: body,
              ),
            ),
            Divider(
              height: 1,
              thickness: 1,
              color: scheme.outline.withValues(alpha: 0.5),
            ),
            // Footer
            Container(
              color: scheme.onSurface.withValues(alpha: 0.03),
              padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
              child: LayoutBuilder(
                builder: (context, c) {
                  final note = footerNote;
                  final showNote = note != null && c.maxWidth >= 360;
                  return Row(
                    children: [
                      if (showNote)
                        Expanded(
                          child: Row(
                            children: [
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 14,
                                color: scheme.onSurface.withValues(alpha: 0.5),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  note,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.poppins(
                                    fontSize: 12,
                                    color: scheme.onSurface.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        const Spacer(),
                      Flexible(
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: actions,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A centred card used by every encryption screen.
class E2eeCard extends StatelessWidget {
  const E2eeCard({
    super.key,
    required this.icon,
    required this.title,
    required this.children,
    this.message,
    this.maxWidth = 460,
  });

  final IconData icon;
  final String title;
  final String? message;
  final List<Widget> children;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Card(
            elevation: 20,
            shadowColor: Colors.black.withValues(alpha: 0.28),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.08),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, size: 30, color: scheme.primary),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (message != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      message!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.7),
                        height: 1.4,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An obscured password field with a show/hide toggle.
class E2eePasswordField extends StatefulWidget {
  const E2eePasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.autofocus = false,
    this.onSubmitted,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String label;
  final bool autofocus;
  final bool enabled;
  final ValueChanged<String>? onSubmitted;

  @override
  State<E2eePasswordField> createState() => _E2eePasswordFieldState();
}

class _E2eePasswordFieldState extends State<E2eePasswordField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: widget.controller,
        autofocus: widget.autofocus,
        enabled: widget.enabled,
        obscureText: _hidden,
        autocorrect: false,
        enableSuggestions: false,
        onSubmitted: widget.onSubmitted,
        decoration: InputDecoration(
          labelText: widget.label,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          prefixIcon: const Icon(Icons.lock_outline_rounded),
          suffixIcon: IconButton(
            tooltip: _hidden ? 'Show' : 'Hide',
            icon: Icon(
              _hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded,
            ),
            onPressed: () => setState(() => _hidden = !_hidden),
          ),
        ),
      ),
    );
  }
}

/// A plain text field in the style of [E2eePasswordField].
class E2eeTextField extends StatelessWidget {
  const E2eeTextField({
    super.key,
    required this.controller,
    required this.label,
    this.icon,
    this.onSubmitted,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String label;
  final IconData? icon;
  final bool enabled;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        enabled: enabled,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.characters,
        onSubmitted: onSubmitted,
        decoration: InputDecoration(
          labelText: label,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          prefixIcon: icon == null ? null : Icon(icon),
        ),
      ),
    );
  }
}

/// A full-width button that shows a spinner while [busy].
class E2eeButton extends StatelessWidget {
  const E2eeButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.secondary = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool busy;
  final bool secondary;

  @override
  Widget build(BuildContext context) {
    final child = busy
        ? const SizedBox(
            height: 20,
            width: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(label);
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: secondary
          ? OutlinedButton(
              style: style,
              onPressed: busy ? null : onPressed,
              child: child,
            )
          : FilledButton(
              style: style,
              onPressed: busy ? null : onPressed,
              child: child,
            ),
    );
  }
}

/// A red message under a form.
class E2eeError extends StatelessWidget {
  const E2eeError(this.text, {super.key});

  final String? text;

  @override
  Widget build(BuildContext context) {
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        text!,
        textAlign: TextAlign.center,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    );
  }
}

/// A highlighted, selectable, copyable code (recovery key, safety code).
class E2eeCodeBox extends StatelessWidget {
  const E2eeCodeBox(this.code, {super.key, this.copyable = true});

  final String code;
  final bool copyable;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              code,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 17,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.2,
              ),
            ),
          ),
          if (copyable)
            IconButton(
              tooltip: 'Copy',
              icon: const Icon(Icons.copy_rounded, size: 20),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (context.mounted) {
                  ScaffoldMessenger.maybeOf(
                    context,
                  )?.showSnackBar(const SnackBar(content: Text('Copied')));
                }
              },
            ),
        ],
      ),
    );
  }
}

/// The recovery key as a text file the admin keeps.
String e2eeRecoveryKeyFileText(String key) {
  final firm = Globals.firmDetails?.firmName;
  final today = DateTime.now().toIso8601String().split('T').first;
  return [
    'Avdok - recovery key',
    if (firm != null && firm.isNotEmpty) 'Firm: $firm',
    'Created: $today',
    '',
    key,
    '',
    "This key is the last way back into your firm's encrypted data if every",
    'admin loses access (forgotten password and no device signed in). Keep',
    'it somewhere safe and private. Avdok cannot see or recover it.',
    'A newer recovery key (Settings > Account) replaces this one.',
  ].join('\n');
}

/// Saves the recovery key as a file (a download on the web, the save sheet
/// on phones, the Downloads folder on desktops). True when it was saved.
Future<bool> e2eeDownloadRecoveryKey(String key) async {
  final saved = await saveFileBytes(
    Uint8List.fromList(utf8.encode(e2eeRecoveryKeyFileText(key))),
    'Avdok-recovery-key.txt',
    mimeType: 'text/plain',
  );
  return saved != null;
}

/// The recovery key with Download and Copy. [onSaved] runs once it was
/// downloaded (callers that require the download enable their next step
/// then).
class E2eeRecoveryKeyPanel extends StatefulWidget {
  const E2eeRecoveryKeyPanel({
    super.key,
    required this.recoveryKey,
    this.onSaved,
  });

  final String recoveryKey;
  final VoidCallback? onSaved;

  @override
  State<E2eeRecoveryKeyPanel> createState() => _E2eeRecoveryKeyPanelState();
}

class _E2eeRecoveryKeyPanelState extends State<E2eeRecoveryKeyPanel> {
  bool _busy = false;
  bool _saved = false;
  String? _error;

  Future<void> _download() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await e2eeDownloadRecoveryKey(widget.recoveryKey);
      if (!mounted) return;
      if (ok) {
        setState(() => _saved = true);
        widget.onSaved?.call();
      } else {
        setState(() => _error = 'The file was not saved. Try again.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not save the file: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        E2eeCodeBox(widget.recoveryKey),
        E2eeButton(
          label: _saved
              ? 'Downloaded - download again'
              : 'Download recovery key',
          busy: _busy,
          secondary: _saved,
          onPressed: _download,
        ),
        if (_saved)
          const Padding(
            padding: EdgeInsets.only(top: 4, bottom: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.check_circle_rounded, color: Colors.green, size: 18),
                SizedBox(width: 6),
                Text('Saved as Avdok-recovery-key.txt'),
              ],
            ),
          ),
        E2eeError(_error),
      ],
    );
  }
}

/// The recovery key inside [text] (a typed key, or the whole downloaded
/// file), or null when there is none.
String? e2eeRecoveryKeyFromText(String text) {
  final m = RegExp(
    r'[A-Z2-7]{4}(?:-[A-Z2-7]{1,4}){5,}',
  ).firstMatch(text.toUpperCase());
  return m?.group(0);
}

/// Lets the user pick the downloaded recovery key file; its key, or null
/// when nothing was picked. Throws when the file holds no recovery key.
Future<String?> e2eePickRecoveryKeyFile() async {
  final result = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['txt'],
    withData: true,
  );
  final bytes = result?.files.single.bytes;
  if (result == null) return null;
  if (bytes == null) throw StateError('Could not read that file.');
  final key = e2eeRecoveryKeyFromText(utf8.decode(bytes, allowMalformed: true));
  if (key == null) {
    throw StateError('That file does not contain an Avdok recovery key.');
  }
  return key;
}
