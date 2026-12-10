import 'download_service_stub.dart'
    if (dart.library.html) 'download_service_web.dart';

Future<String?> downloadFile(String fileUrl, {String? fileName}) {
  return downloadFileImpl(fileUrl, fileName: fileName);
}
