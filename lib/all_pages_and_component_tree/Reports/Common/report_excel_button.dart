import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../../Global/functions/save_file.dart';
import '../../../../Global/toast/toast_service.dart';

class ReportExcelButton extends StatefulWidget {
  final String fileName;
  final Uint8List Function() buildBytes;
  final Future<String?> Function(Uint8List bytes, String fileName)? saveFile;

  /// Runs before the file is built (e.g. to ask which columns to include).
  /// Returning false cancels the export.
  final Future<bool> Function()? beforeExport;

  const ReportExcelButton({
    super.key,
    required this.fileName,
    required this.buildBytes,
    this.saveFile,
    this.beforeExport,
  });

  @override
  State<ReportExcelButton> createState() => _ReportExcelButtonState();
}

class _ReportExcelButtonState extends State<ReportExcelButton> {
  bool _saving = false;

  Future<void> _export() async {
    if (_saving) return;
    final before = widget.beforeExport;
    if (before != null && !await before()) return;
    if (!mounted) return;
    final fileName = widget.fileName;
    final save = widget.saveFile;
    setState(() => _saving = true);
    try {
      final bytes = widget.buildBytes();
      final path = save != null
          ? await save(bytes, fileName)
          : await saveFileBytes(bytes, fileName, mimeType: kMimeXlsx);
      if (!mounted) return;
      if (path == null) return;
      ToastService.show(
        path == 'web_download'
            ? 'Download started: $fileName'
            : 'Saved to $path',
      );
    } catch (error, stack) {
      debugPrint('Excel export failed: $error\n$stack');
      if (mounted) {
        ToastService.show('Could not export Excel', type: ToastType.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const color = Colors.green;
    return IconButton(
      tooltip: 'Export Excel',
      onPressed: _saving ? null : _export,
      style: IconButton.styleFrom(
        foregroundColor: color,
        backgroundColor: color.withValues(alpha: 0.08),
        padding: const EdgeInsets.all(8),
        minimumSize: const Size(36, 36),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: color.withValues(alpha: 0.2)),
        ),
      ),
      icon: _saving
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: color),
            )
          : const Icon(Icons.table_view_rounded, size: 18),
    );
  }
}
