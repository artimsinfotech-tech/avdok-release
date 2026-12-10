import 'package:avdok/services/e2ee/e2ee_session.dart';
import 'package:flutter_test/flutter_test.dart';

/// The securing wizard waits for an active plan, decided from the `firms`
/// row the server returns - never from the cached firm, which can lack the
/// plan dates after an update and would read as "no plan".
void main() {
  String day(int fromToday) => DateTime.now()
      .add(Duration(days: fromToday))
      .toIso8601String()
      .split('T')
      .first;

  test('paid plan running: not blocked', () {
    expect(E2eeSession.planBlockedIn({'paid_upto_date': day(300)}), isFalse);
  });

  test('paid plan expired: blocked', () {
    expect(E2eeSession.planBlockedIn({'paid_upto_date': day(-3)}), isTrue);
  });

  test('on trial: not blocked; trial over: blocked', () {
    final later = DateTime.now().toUtc().add(const Duration(days: 2));
    final earlier = DateTime.now().toUtc().subtract(const Duration(days: 2));
    expect(
      E2eeSession.planBlockedIn({'trial_ends_at': later.toIso8601String()}),
      isFalse,
    );
    expect(
      E2eeSession.planBlockedIn({'trial_ends_at': earlier.toIso8601String()}),
      isTrue,
    );
  });

  test('no plan picked yet: blocked', () {
    expect(
      E2eeSession.planBlockedIn({
        'paid_upto_date': null,
        'trial_ends_at': null,
      }),
      isTrue,
    );
  });

  test('the production shape: paid till next year', () {
    expect(
      E2eeSession.planBlockedIn({
        'e2ee_state': 'off',
        'e2ee_key_version': 1,
        'paid_upto_date': '2027-10-12',
        'trial_ends_at': null,
      }),
      isFalse,
    );
  });
}
