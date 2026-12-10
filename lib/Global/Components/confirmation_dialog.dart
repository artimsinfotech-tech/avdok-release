import 'package:material_ui/material_ui.dart';
import '../widgets/custom_textfield.dart';
import '../toast/toast_service.dart';

class ConfirmationDialog extends StatefulWidget {
  final String title;
  final String message;
  final String confirmText;
  final String? loadingText;
  final String cancelText;
  final bool showCancelButton;
  final dynamic onConfirm; // Can be VoidCallback or Future<void> Function()
  final VoidCallback? onCancel;
  final bool isDestructive;
  final bool fromLogout;
  final IconData? icon;
  final bool doubleConfirm;
  final String? doubleConfirmText;

  const ConfirmationDialog({
    super.key,
    required this.title,
    required this.message,
    this.confirmText = 'Confirm',
    this.loadingText,
    this.cancelText = 'Cancel',
    this.showCancelButton = true,
    required this.onConfirm,
    this.onCancel,
    this.isDestructive = false,
    this.fromLogout = false,
    this.icon,
    this.doubleConfirm = false,
    this.doubleConfirmText,
  });

  @override
  State<ConfirmationDialog> createState() => _ConfirmationDialogState();

  /// Convenience method to show the dialog
  static Future<bool?> show({
    required BuildContext context,
    required String title,
    required String message,
    String confirmText = 'Confirm',
    String? loadingText,
    String cancelText = 'Cancel',
    bool showCancelButton = true,
    required dynamic onConfirm,
    VoidCallback? onCancel,
    bool isDestructive = false,
    bool fromLogout = false,
    IconData? icon,
    bool barrierDismissible = true,
    bool doubleConfirm = false,
    String? doubleConfirmText,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (BuildContext context) {
        return ConfirmationDialog(
          title: title,
          message: message,
          confirmText: confirmText,
          loadingText: loadingText,
          cancelText: cancelText,
          showCancelButton: showCancelButton,
          onConfirm: onConfirm,
          onCancel: onCancel,
          isDestructive: isDestructive,
          fromLogout: fromLogout,
          icon: icon,
          doubleConfirm: doubleConfirm,
          doubleConfirmText: doubleConfirmText,
        );
      },
    );
  }
}

class _ConfirmationDialogState extends State<ConfirmationDialog> {
  bool _isLoading = false;
  final TextEditingController _confirmController = TextEditingController();
  bool _showError = false;

  @override
  void dispose() {
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _handleConfirm() async {
    if (widget.doubleConfirm) {
      if (_confirmController.text != widget.doubleConfirmText) {
        setState(() {
          _showError = true;
        });
        ToastService.show(
          'Input does not match the required confirmation text',
          type: ToastType.error,
        );
        return;
      }
    }

    if (!widget.fromLogout) {
      Navigator.of(context).pop(true);
      if (widget.onConfirm is Future<void> Function()) {
        widget.onConfirm();
      } else if (widget.onConfirm is VoidCallback) {
        widget.onConfirm();
      }
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      if (widget.onConfirm is Future<void> Function()) {
        await widget.onConfirm();
      } else if (widget.onConfirm is VoidCallback) {
        widget.onConfirm();
      }

      if (mounted) {
        final route = ModalRoute.of(context);
        if (route != null && route.isCurrent) {
          Navigator.of(context).pop(true);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        // Optionally show an error message
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final primaryColor = widget.isDestructive
        ? colorScheme.error
        : colorScheme.primary;
    final primaryOnColor = widget.isDestructive
        ? colorScheme.onError
        : colorScheme.onPrimary;

    return PopScope(
      canPop: !_isLoading, // Block back button during loading
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 40),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 400),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.2),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.1),
                blurRadius: 20,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: primaryColor.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(widget.icon, color: primaryColor, size: 32),
                ),
                const SizedBox(height: 16),
              ],
              Text(
                widget.title,
                textAlign: TextAlign.center,
                style: textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                widget.message,
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.7),
                  height: 1.5,
                ),
              ),
              if (widget.doubleConfirm) ...[
                const SizedBox(height: 20),
                RichText(
                  textAlign: TextAlign.center,
                  text: TextSpan(
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                      fontWeight: FontWeight.bold,
                    ),
                    children: [
                      const TextSpan(
                        text:
                            'To proceed, please enter the following to confirm: "',
                      ),
                      TextSpan(
                        text: widget.doubleConfirmText,
                        style: TextStyle(
                          color: colorScheme.error,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const TextSpan(text: '"'),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                CustomTextField(
                  controller: _confirmController,
                  hintText: 'Enter confirmation text',
                  autofocus: true,
                  validate: _showError,
                  isRequired: true,
                  onChanged: (value) {
                    if (_showError) {
                      setState(() {
                        _showError = false;
                      });
                    }
                  },
                ),
              ],
              const SizedBox(height: 24),
              Row(
                children: [
                  if (widget.showCancelButton) ...[
                    Expanded(
                      child: TextButton(
                        onPressed: _isLoading
                            ? null
                            : () {
                                if (widget.onCancel != null) {
                                  widget.onCancel!();
                                } else {
                                  Navigator.of(context).pop(false);
                                }
                              },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: colorScheme.outline.withValues(alpha: 0.3),
                            ),
                          ),
                        ),
                        child: Text(
                          widget.cancelText,
                          textAlign: TextAlign.center,
                          style: textTheme.titleMedium?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.7),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                  ],
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _isLoading ? null : _handleConfirm,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryColor,
                        foregroundColor: primaryOnColor,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _isLoading
                          ? Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: primaryOnColor,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    widget.loadingText ?? widget.confirmText,
                                    textAlign: TextAlign.center,
                                    style: textTheme.titleSmall?.copyWith(
                                      color: primaryOnColor,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            )
                          : Text(
                              widget.confirmText,
                              textAlign: TextAlign.center,
                              style: textTheme.titleMedium?.copyWith(
                                color: primaryOnColor,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
