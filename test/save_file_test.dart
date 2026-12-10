import 'dart:io';

import 'package:avdok/Global/functions/save_file_native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('avdok_excel_save_test_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'getDownloadsDirectory' ||
          call.method == 'getApplicationDocumentsDirectory') {
        return directory.path;
      }
      return null;
    });
  });

  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });

  test('desktop saves supplied bytes into Downloads', () async {
    final bytes = Uint8List.fromList([80, 75, 3, 4, 1, 2]);
    final result = await saveFileBytes(bytes, 'Report.xlsx');
    expect(result, p.join(directory.path, 'Report.xlsx'));
    expect(await File(result!).readAsBytes(), bytes);
  });

  test('repeated exports do not overwrite the earlier file', () async {
    final first = await saveFileBytes(Uint8List.fromList([1]), 'Report.xlsx');
    final second = await saveFileBytes(Uint8List.fromList([2]), 'Report.xlsx');
    expect(first, isNot(second));
    expect(p.basename(second!), 'Report (1).xlsx');
    expect(await File(first!).readAsBytes(), [1]);
    expect(await File(second).readAsBytes(), [2]);
  });

  test(
    'unsafe filename characters cannot escape the download directory',
    () async {
      final result = await saveFileBytes(
        Uint8List.fromList([1]),
        'A/B:Client.xlsx',
      );
      expect(p.dirname(result!), directory.path);
      expect(p.basename(result), 'A_B_Client.xlsx');
    },
  );
}
