import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:open_filex/open_filex.dart';

/// Stub for native platforms — this function should never be called on native
/// since pdf_viewer.dart guards with kIsWeb. It exists only to satisfy the
/// conditional import.
Widget buildWebPdfViewer(String url) {
  throw UnsupportedError('buildWebPdfViewer is only supported on web');
}

/// Stub for native platforms
String createBlobUrlFromBytes(Uint8List bytes) {
  throw UnsupportedError('createBlobUrlFromBytes is only supported on web');
}

/// Opens the PDF in the default browser so the user can use the browser's
/// native print dialog (Cmd+P / Ctrl+P).
Future<void> printPdfBytes(Uint8List bytes) async {
  try {
    final tempDir = Directory.systemTemp.createTempSync('avdok_print_');
    final tempFile = File(p.join(tempDir.path, 'invoice.pdf'));
    await tempFile.writeAsBytes(bytes);
    if (Platform.isMacOS) {
      await Process.run('open', ['-a', 'Preview', tempFile.path]);
    } else if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', tempFile.path]);
    } else {
      await Process.run('xdg-open', [tempFile.path]);
    }
  } catch (e) {
    debugPrint('printPdfBytes native error: $e');
  }
}

/// Downloads/saves PDF bytes on native platforms
Future<String?> downloadPdfBytes(Uint8List bytes, String fileName) async {
  try {
    if (Platform.isAndroid) {
      String filePath;
      final downloadsDir = Directory('/storage/emulated/0/Download');

      // Android 10+ (API 29+): no permission needed for public Downloads.
      // Android 9 and below: WRITE_EXTERNAL_STORAGE required.
      bool canWriteDownloads = true;
      if (downloadsDir.existsSync()) {
        final sdkInt = await _getAndroidSdkInt();
        if (sdkInt != null && sdkInt < 29) {
          final status = await Permission.storage.request();
          canWriteDownloads = status.isGranted;
        }
      }

      if (canWriteDownloads && downloadsDir.existsSync()) {
        filePath = p.join(downloadsDir.path, fileName);
      } else {
        final dir = await getApplicationDocumentsDirectory();
        filePath = p.join(dir.path, fileName);
      }
      await File(filePath).writeAsBytes(bytes);
      await OpenFilex.open(filePath);
      return filePath;
    }

    if (Platform.isIOS) {
      final dir = await getApplicationDocumentsDirectory();
      final filePath = p.join(dir.path, fileName);
      await File(filePath).writeAsBytes(bytes);
      await OpenFilex.open(filePath);
      return filePath;
    }

    // macOS / Windows / Linux
    Directory? dir = await getDownloadsDirectory();
    dir ??= await getApplicationDocumentsDirectory();
    final filePath = p.join(dir.path, fileName);
    await File(filePath).writeAsBytes(bytes);
    return filePath;
  } catch (e) {
    debugPrint('pdf_viewer_native: Error saving file: $e');
    return null;
  }
}

Future<int?> _getAndroidSdkInt() async {
  try {
    final result = await Process.run('getprop', ['ro.build.version.sdk']);
    return int.tryParse(result.stdout.toString().trim());
  } catch (_) {
    return null;
  }
}

/// No-op on native — blob URLs only exist on the web platform.
void revokeBlobUrl(String url) {}
