import 'package:avdok/services/app_update/microsoft_store.dart';
import 'package:avdok/services/app_update/release_feed.dart';
import 'package:avdok/services/app_update/release_version.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ReleaseVersion v(String s) => ReleaseVersion.tryParse(s)!;

  group('ReleaseVersion', () {
    test('published version vs running pubspec version', () {
      expect(v('0.1.43').isNewerThan(v('0.1.42+28')), isTrue);
      expect(v('0.1.42').isNewerThan(v('0.1.42+28')), isFalse);
      expect(v('v0.1.42+29').isNewerThan(v('0.1.42+28')), isTrue);
      expect(v('1.0').isNewerThan(v('0.9.9+99')), isTrue);
    });

    test('version.json halves', () {
      expect(ReleaseVersion.fromParts('0.1.42', '28'), v('0.1.42+28'));
      expect(ReleaseVersion.fromParts('0.1.42', ''), v('0.1.42'));
    });
  });

  group('microsoftStoreUri', () {
    test('store web links become ms-windows-store links', () {
      expect(
        microsoftStoreUri('https://apps.microsoft.com/detail/9nblggh4nns1'),
        'ms-windows-store://pdp/?productid=9NBLGGH4NNS1',
      );
      expect(
        microsoftStoreUri(
          'https://apps.microsoft.com/detail/9NBLGGH4NNS1?hl=en-in&gl=IN',
        ),
        'ms-windows-store://pdp/?productid=9NBLGGH4NNS1',
      );
    });

    test('other links are not store links', () {
      expect(microsoftStoreUri('https://avdok.com/Avdok-Setup.exe'), isNull);
    });
  });

  test('ChangelogEntry parses the workspace format', () {
    final entry = ChangelogEntry.fromRow({
      'id': 'a',
      'version': 'v0.1.43',
      'heading': 'Faster sync',
      'sub_heading': null,
      'created_at': '2026-12-05T10:00:00Z',
      'change_list': [
        {
          'type': 'new',
          'text': 'Update banner\nShows when a new version is out.',
        },
        {'type': 'fixed', 'text': 'Crash on login'},
        {'type': 'bogus', 'text': 'dropped'},
      ],
    });
    expect(entry.version, '0.1.43');
    expect(entry.changes, hasLength(2));
    expect(entry.changes.first.title, 'Update banner');
    expect(entry.changes.first.description, 'Shows when a new version is out.');
    expect(entry.changes.last.description, '');
  });
}
