import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Uses the system save sheet on mobile (no broad storage permission).
/// Desktop exports go to Downloads, without overwriting an earlier export.
/// Returns null on cancellation; save failures are thrown to the caller.
Future<String?> saveFileBytes(
  Uint8List bytes,
  String fileName, {
  String mimeType = 'application/octet-stream',
}) async {
  final name = fileName
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
      .trim();
  if (name.isEmpty) throw ArgumentError.value(fileName, 'fileName');

  if (Platform.isAndroid || Platform.isIOS) {
    final extension = p.extension(name).replaceFirst('.', '');
    return FilePicker.saveFile(
      fileName: name,
      bytes: bytes,
      type: extension.isEmpty ? FileType.any : FileType.custom,
      allowedExtensions: extension.isEmpty ? null : [extension],
    );
  }

  final directory =
      await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
  await directory.create(recursive: true);
  var file = File(p.join(directory.path, name));
  var suffix = 1;
  while (await file.exists()) {
    file = File(
      p.join(
        directory.path,
        '${p.basenameWithoutExtension(name)} (${suffix++})${p.extension(name)}',
      ),
    );
  }
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}
