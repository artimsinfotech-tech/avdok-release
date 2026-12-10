import 'package:avdok/database/sync_to_drift_and_subscribe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('fetchAllPages retrieves all 30000 filtered rows', () async {
    final rows = List<int>.generate(30000, (index) => index);
    final requests = <(int, int)>[];

    final pages = await fetchAllPages<int>((start, end) async {
      requests.add((start, end));
      if (start >= rows.length) return [];
      return rows.sublist(start, (end + 1).clamp(0, rows.length));
    }).toList();

    expect(pages.expand((page) => page), orderedEquals(rows));
    expect(requests.length, 31); // The final empty page confirms completion.
    expect(requests.first, (0, 999));
    expect(requests.last, (30000, 30999));
  });

  test('fetchAllPages handles a partially filled final page', () async {
    final rows = List<int>.generate(2305, (index) => index);
    final pages = await fetchAllPages<int>((start, end) async {
      if (start >= rows.length) return [];
      return rows.sublist(start, (end + 1).clamp(0, rows.length));
    }).toList();

    expect(pages.map((page) => page.length), [1000, 1000, 305]);
  });
}
