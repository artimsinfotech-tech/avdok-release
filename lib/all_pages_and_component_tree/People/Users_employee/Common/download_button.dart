import 'package:material_ui/material_ui.dart';
import '../../../../services/download_service.dart';
import '../../../../Global/toast/toast_service.dart';

class DownloadButton extends StatefulWidget {
  final String filePath;
  final String? fileName;
  final String label;
  final ColorScheme colorScheme;
  final bool showLabel;
  final Function(String path)? onDownloadSuccess;

  const DownloadButton({
    super.key,
    required this.filePath,
    this.fileName,
    required this.label,
    required this.colorScheme,
    this.showLabel = false,
    this.onDownloadSuccess,
  });

  @override
  State<DownloadButton> createState() => _DownloadButtonState();
}

class _DownloadButtonState extends State<DownloadButton> {
  bool _isLoading = false;

  Future<void> _handleDownload() async {
    setState(() => _isLoading = true);
    try {
      final downloadedPath = await downloadFile(
        widget.filePath,
        fileName: widget.fileName,
      );
      if (downloadedPath != null && mounted) {
        ToastService.show(
          'Downloaded successfully: ${widget.label}',
          type: ToastType.success,
        );
        widget.onDownloadSuccess?.call(downloadedPath);
      } else if (downloadedPath == null && mounted) {
        ToastService.show(
          'Could not download: ${widget.label}',
          type: ToastType.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.showLabel) {
      return TextButton.icon(
        onPressed: _isLoading ? null : _handleDownload,
        icon: _isLoading
            ? SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: widget.colorScheme.primary,
                ),
              )
            : const Icon(Icons.download_outlined, size: 16),
        label: const Text(
          'Download',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          backgroundColor: widget.colorScheme.secondaryContainer.withValues(
            alpha: 0.5,
          ),
          foregroundColor: widget.colorScheme.onSecondaryContainer,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );
    }

    return IconButton(
      onPressed: _isLoading ? null : _handleDownload,
      icon: _isLoading
          ? SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: widget.colorScheme.primaryContainer,
              ),
            )
          : const Icon(Icons.download_outlined, size: 16),
      tooltip: 'Download',
      style: IconButton.styleFrom(
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(32, 32),
        maximumSize: const Size(32, 32),
        backgroundColor: widget.colorScheme.secondaryContainer,
        foregroundColor: widget.colorScheme.onSecondaryContainer,
      ),
    );
  }
}
