import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/digital_signature/pdf_signer.dart';
import '../../services/digital_signature/token_service.dart';
import '../../services/globals.dart';

/// Signs a PDF with the admin's DSC USB token (Windows / macOS):
/// find tokens → pick a certificate → PIN → sign, with a blocking progress
/// dialog for each slow step and a dialog for every failure.
class DigitalSignatureFlow {
  DigitalSignatureFlow._();

  static const _driverPathsKey = 'dsc_driver_paths';

  /// Admins only, desktop apps only.
  static bool get isAvailable {
    if (kIsWeb || !(Platform.isWindows || Platform.isMacOS)) return false;
    final user = Globals.userDetails;
    return user?.admin == true || user?.adminAdvocate == true;
  }

  /// Runs the whole flow. [generate] builds the PDF with the given signer
  /// (it signs while the PDF is saved). Returns the signed bytes, or null
  /// when the user cancelled or it failed; failures were already shown.
  static Future<Uint8List?> run(
    BuildContext context, {
    required Future<Uint8List> Function(DscPdfSigner signer) generate,
    String documentLabel = 'document',
    String? reason,
  }) async {
    // 1. Find signing certificates on connected tokens.
    List<DscCertificate> found;
    while (true) {
      if (!context.mounted) return null;
      final DscDiscoveryResult result;
      try {
        final extra = await _savedDriverPaths();
        if (!context.mounted) return null;
        result = await _withProgress(
          context,
          title: 'Looking for digital signature…',
          message: 'Checking connected DSC tokens',
          work: () => discoverDscCertificates(extraDrivers: extra),
        );
      } catch (e) {
        if (context.mounted) await showError(context, e);
        return null;
      }
      if (result.certificates.isNotEmpty) {
        found = result.certificates;
        break;
      }
      if (!context.mounted) return null;
      final action = await _showNothingFound(context, result);
      if (action == _NothingFoundAction.chooseDriver) {
        final picked = await _pickDriver();
        if (picked != null) await _saveDriverPath(picked);
      } else if (action != _NothingFoundAction.retry) {
        return null;
      }
    }

    // 2. Choose one. Ask only when there is more than one.
    final now = DateTime.now();
    final usable = found.where((c) => c.info.isValidAt(now)).toList();
    if (!context.mounted) return null;
    if (usable.isEmpty) {
      await showError(
        context,
        DscException(
          DscErrorCode.noCertificate,
          found.length == 1
              ? 'The digital signature on your token '
                    '(${found.first.info.subjectName}) has expired or is '
                    'not valid yet.'
              : 'All digital signatures on your tokens have expired or are '
                    'not valid yet.',
        ),
      );
      return null;
    }
    final DscCertificate? chosen = found.length == 1
        ? usable.first
        : await showDialog<DscCertificate>(
            context: context,
            builder: (_) => _CertificatePickerDialog(
              certificates: found,
              documentLabel: documentLabel,
            ),
          );
    if (chosen == null || !context.mounted) return null;

    // 3. PIN, checked on the token before the PDF is built.
    String? pin;
    String? pinError;
    while (true) {
      if (!context.mounted) return null;
      if (!chosen.protectedAuthPath) {
        pin = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _PinDialog(certificate: chosen, errorText: pinError),
        );
        if (pin == null || !context.mounted) return null;
      }
      try {
        await _withProgress(
          context,
          title: 'Verifying PIN…',
          message: chosen.protectedAuthPath
              ? 'Enter the PIN on your token'
              : chosen.tokenLabel,
          work: () => verifyDscPin(chosen, pin),
        );
        break;
      } on DscException catch (e) {
        if (e.code == DscErrorCode.wrongPin && !chosen.protectedAuthPath) {
          pinError = e.message;
          if (!context.mounted) return null;
          continue;
        }
        if (context.mounted) await showError(context, e);
        return null;
      } catch (e) {
        if (context.mounted) await showError(context, e);
        return null;
      }
    }

    // 4. Build and sign.
    if (!context.mounted) return null;
    try {
      return await _withProgress(
        context,
        title: 'Digitally signing the $documentLabel…',
        message: 'Keep the DSC token plugged in',
        work: () => generate(
          DscPdfSigner(certificate: chosen, pin: pin, reason: reason),
        ),
      );
    } catch (e) {
      debugPrint('Digital signing failed: $e');
      if (context.mounted) await showError(context, e);
      return null;
    }
  }

  /// "Done" dialog after a signed PDF is saved, with an Open button.
  static Future<void> showSaved(BuildContext context, String path) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => _FlowDialog(
        icon: Icons.verified_rounded,
        iconColor: Colors.green.shade700,
        title: 'Digitally signed PDF downloaded',
        body: [
          const Text('The PDF was signed with your digital signature.'),
          const SizedBox(height: 10),
          SelectableText(
            path,
            style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
              color: Theme.of(ctx).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Done'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              OpenFilex.open(path);
            },
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: const Text('Open'),
          ),
        ],
      ),
    );
  }

  /// Error dialog for any failure in the flow.
  static Future<void> showError(BuildContext context, Object error) {
    final dsc = error is DscException ? error : null;
    final title = switch (dsc?.code) {
      DscErrorCode.noDriver ||
      DscErrorCode.noCertificate ||
      DscErrorCode.tokenRemoved => 'Digital signature not found',
      DscErrorCode.pinLocked => 'Token PIN locked',
      DscErrorCode.unsupported => 'Not available here',
      _ => 'Digital signature failed',
    };
    return showDialog<void>(
      context: context,
      builder: (ctx) => _FlowDialog(
        icon: Icons.error_outline_rounded,
        iconColor: Theme.of(ctx).colorScheme.error,
        title: title,
        body: [
          Text(dsc?.message ?? 'Something went wrong while signing the PDF.'),
          if ((dsc?.detail ?? (dsc == null ? '$error' : null)) != null) ...[
            const SizedBox(height: 10),
            SelectableText(
              dsc?.detail ?? '$error',
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  // ── helpers ────────────────────────────────────────────────────────────────

  static Future<T> _withProgress<T>(
    BuildContext context, {
    required String title,
    String? message,
    required Future<T> Function() work,
  }) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ProgressDialog(title: title, message: message),
    );
    navigator.push(route);
    try {
      return await work();
    } finally {
      if (route.isActive) navigator.removeRoute(route);
    }
  }

  static Future<_NothingFoundAction?> _showNothingFound(
    BuildContext context,
    DscDiscoveryResult result,
  ) {
    final noDriver = result.driversLoaded.isEmpty;
    return showDialog<_NothingFoundAction>(
      context: context,
      builder: (ctx) => _FlowDialog(
        icon: Icons.usb_off_rounded,
        iconColor: Theme.of(ctx).colorScheme.error,
        title: 'No digital signature found',
        body: [
          Text(
            noDriver
                ? 'No DSC token driver was found on this computer. Install '
                      'the driver that came with your token (for example '
                      'ePass2003 or ProxKey), plug the token in and try again.'
                : 'No digital signature was found. Make sure your DSC token '
                      'is plugged in, then try again.',
          ),
          const SizedBox(height: 8),
          Text(
            'If the driver is installed in another folder, choose its file '
            '(${Platform.isWindows ? '.dll' : '.dylib'}).',
            style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
              color: Theme.of(ctx).colorScheme.onSurfaceVariant,
            ),
          ),
          for (final p in result.problems.take(3)) ...[
            const SizedBox(height: 6),
            Text(
              p,
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          OutlinedButton(
            onPressed: () =>
                Navigator.of(ctx).pop(_NothingFoundAction.chooseDriver),
            child: const Text('Choose driver'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(_NothingFoundAction.retry),
            child: const Text('Try again'),
          ),
        ],
      ),
    );
  }

  static Future<String?> _pickDriver() async {
    try {
      final result = await FilePicker.pickFiles(
        dialogTitle: 'Choose the DSC token driver (PKCS#11)',
        type: FileType.custom,
        allowedExtensions: Platform.isWindows ? ['dll'] : ['dylib', 'so'],
      );
      return result?.files.single.path;
    } catch (e) {
      debugPrint('Driver pick failed: $e');
      return null;
    }
  }

  static Future<List<String>> _savedDriverPaths() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_driverPathsKey) ?? const [];
  }

  static Future<void> _saveDriverPath(String path) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_driverPathsKey) ?? [];
    if (!list.contains(path)) {
      await prefs.setStringList(_driverPathsKey, [path, ...list]);
    }
  }
}

enum _NothingFoundAction { retry, chooseDriver }

// ── Dialogs ──────────────────────────────────────────────────────────────────

class _FlowDialog extends StatelessWidget {
  const _FlowDialog({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.body,
    required this.actions,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final List<Widget> body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: cs.surface,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: iconColor.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icon, color: iconColor, size: 24),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              DefaultTextStyle.merge(
                style: Theme.of(context).textTheme.bodyMedium,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: body,
                ),
              ),
              const SizedBox(height: 24),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: actions,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({required this.title, this.message});

  final String title;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return PopScope(
      canPop: false,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: cs.surface,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: cs.primary,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
                if (message != null && message!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    message!,
                    textAlign: TextAlign.center,
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CertificatePickerDialog extends StatefulWidget {
  const _CertificatePickerDialog({
    required this.certificates,
    required this.documentLabel,
  });

  final List<DscCertificate> certificates;
  final String documentLabel;

  @override
  State<_CertificatePickerDialog> createState() =>
      _CertificatePickerDialogState();
}

class _CertificatePickerDialogState extends State<_CertificatePickerDialog> {
  DscCertificate? _selected;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    for (final c in widget.certificates) {
      if (c.info.isValidAt(now)) {
        _selected = c;
        break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final now = DateTime.now();
    final dateFmt = DateFormat('dd MMM yyyy');

    return _FlowDialog(
      icon: Icons.badge_outlined,
      iconColor: cs.primary,
      title: 'Choose digital signature',
      body: [
        Text(
          'More than one digital signature was found. Which one should sign '
          'this ${widget.documentLabel}?',
        ),
        const SizedBox(height: 14),
        for (final c in widget.certificates) ...[
          Builder(
            builder: (_) {
              final info = c.info;
              final valid = info.isValidAt(now);
              final selected = identical(c, _selected);
              return MouseRegion(
                cursor: valid
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.forbidden,
                child: GestureDetector(
                  onTap: valid ? () => setState(() => _selected = c) : null,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: selected
                          ? cs.primary.withValues(alpha: 0.08)
                          : cs.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected
                            ? cs.primary
                            : cs.outline.withValues(alpha: 0.4),
                        width: selected ? 1.5 : 1,
                      ),
                    ),
                    child: Opacity(
                      opacity: valid ? 1 : 0.5,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            selected
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                            size: 20,
                            color: selected ? cs.primary : cs.outline,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  info.subjectName,
                                  style: tt.bodyLarge?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Issued by ${info.issuerName}',
                                  style: tt.bodySmall,
                                ),
                                Text(
                                  valid
                                      ? 'Valid till '
                                            '${dateFmt.format(info.notAfter.toLocal())}'
                                      : info.notAfter.isBefore(now.toUtc())
                                      ? 'Expired on '
                                            '${dateFmt.format(info.notAfter.toLocal())}'
                                      : 'Valid from '
                                            '${dateFmt.format(info.notBefore.toLocal())}',
                                  style: tt.bodySmall?.copyWith(
                                    color: valid ? null : cs.error,
                                  ),
                                ),
                                if (c.tokenLabel.isNotEmpty)
                                  Text(
                                    'Token: ${c.tokenLabel}',
                                    style: tt.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
        ],
      ],
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _selected == null
              ? null
              : () => Navigator.of(context).pop(_selected),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.certificate, this.errorText});

  final DscCertificate certificate;
  final String? errorText;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _controller = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_controller.text.isEmpty) return;
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final info = widget.certificate.info;
    return _FlowDialog(
      icon: Icons.key_rounded,
      iconColor: cs.primary,
      title: 'Enter token PIN',
      body: [
        Text(
          info.subjectName,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        Text(
          [
            'Issued by ${info.issuerName}',
            if (widget.certificate.tokenLabel.isNotEmpty)
              widget.certificate.tokenLabel,
          ].join(' · '),
          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        TextField(
          selectAllOnFocus: false,
          controller: _controller,
          autofocus: true,
          obscureText: _obscure,
          enableSuggestions: false,
          autocorrect: false,
          onSubmitted: (_) => _submit(),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'DSC token PIN',
            errorText: widget.errorText,
            errorMaxLines: 3,
            filled: true,
            fillColor: cs.primary.withValues(alpha: 0.05),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            suffixIcon: IconButton(
              tooltip: _obscure ? 'Show PIN' : 'Hide PIN',
              icon: Icon(
                _obscure ? Icons.visibility_rounded : Icons.visibility_off,
              ),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
        ),
      ],
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _controller.text.isEmpty ? null : _submit,
          icon: const Icon(Icons.draw_rounded, size: 18),
          label: const Text('Sign'),
        ),
      ],
    );
  }
}
