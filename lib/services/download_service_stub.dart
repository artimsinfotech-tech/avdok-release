import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'supabase_storage_service.dart';

Future<String?> downloadFileImpl(String fileUrl, {String? fileName}) async {
  try {
    // Files are written to the app's own folder (or Downloads on desktop), so
    // no storage permission is needed on any platform.
    final trimmed = fileUrl.trim();

    // Resolve the download URL. Files in the private bucket are fetched as the
    // signed-in user; anything else (legacy public files) is fetched as-is.
    final objectKey = SupabaseStorageService.extractObjectKeyFromUrl(trimmed);
    final isOwnObject = objectKey != null;
    final String downloadUrl = isOwnObject
        ? SupabaseStorageService.getObjectUrl(objectKey)
        : trimmed;
    final String normalizedPath = objectKey ?? trimmed;

    // Resolve filename with extension
    String resolvedName = fileName?.trim() ?? '';
    final pathSegments = normalizedPath.split('/');
    final lastSegment = pathSegments.last;

    if (resolvedName.isEmpty) {
      resolvedName = lastSegment;
    } else if (!resolvedName.contains('.')) {
      if (lastSegment.contains('.')) {
        final extension = lastSegment.split('.').last;
        resolvedName = '$resolvedName.$extension';
      }
    }

    // Our files are downloaded as the signed-in user and decrypted.
    final bytes = await SupabaseStorageService.readBytes(downloadUrl);

    // Get download directory
    Directory? dir;
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      dir = await getDownloadsDirectory();
    }

    // Fallback for mobile or if Downloads is not available
    dir ??= await getApplicationDocumentsDirectory();

    final filePath = p.join(dir.path, resolvedName);
    final file = File(filePath);
    await file.writeAsBytes(bytes);

    return filePath;
  } catch (e) {
    return null;
  }
}
