import 'package:supabase_flutter/supabase_flutter.dart';

import '../database/database.dart';
import 'e2ee/e2ee_login_kdf.dart';
import 'member_pause.dart';

/// One section that still holds data of an employee (Cases, Tasks, Leaves,
/// Loans, Payroll ...) and how many records it has.
class EmployeeDataBlocker {
  const EmployeeDataBlocker(this.section, this.count);

  final String section;
  final int count;

  /// "Attendance (16 records)".
  String get label => '$section ($count ${count == 1 ? 'record' : 'records'})';
}

/// The employee cannot be deleted because [blockers] still hold their data.
class EmployeeHasData implements Exception {
  EmployeeHasData(this.blockers);

  final List<EmployeeDataBlocker> blockers;

  @override
  String toString() =>
      'This employee still has data in ${blockers.map((b) => b.section).join(', ')}. '
      'Clear it first.';
}

/// Permanently deleting an employee (Employees → a terminated user, or an
/// employee who is not a user → Delete Employee).
///
/// Allowed only when nothing live is attached to the employee any more
/// (`employee_delete_blockers`), after the admin's password is re-checked by
/// the `delete_employee` edge function (20261210130000_delete_employee.sql).
class EmployeeDeletion {
  EmployeeDeletion._();

  static SupabaseClient get _supa => Supabase.instance.client;

  static List<EmployeeDataBlocker> _parse(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map && item['section'] is String)
          EmployeeDataBlocker(
            item['section'] as String,
            (item['count'] as num?)?.toInt() ?? 0,
          ),
    ];
  }

  /// The sections that still hold data of the employee with `users.id`
  /// [employeeId]; empty when the employee can be deleted.
  static Future<List<EmployeeDataBlocker>> blockers(String employeeId) async {
    final res = await _supa
        .rpc('employee_delete_blockers', params: {'p_employee_id': employeeId})
        .timeout(const Duration(seconds: 20));
    return _parse(res);
  }

  /// Deletes the employee after the server re-checks the admin's [password].
  /// Throws [PasswordCheckFailed] for a wrong password, [EmployeeHasData] when
  /// data appeared meanwhile, a [String] for anything else.
  static Future<void> delete({
    required String employeeId,
    required String password,
  }) async {
    final email = _supa.auth.currentUser?.email;
    if (email == null) throw PasswordCheckFailed('Please sign in again.');
    final secret = (await E2eeLoginKdf.derive(email, password)).loginSecret;

    Object? data;
    try {
      data =
          (await _supa.functions
                  .invoke(
                    'delete_employee',
                    body: {'employee_id': employeeId, 'login_secret': secret},
                  )
                  .timeout(const Duration(seconds: 45)))
              .data;
    } on FunctionException catch (e) {
      data = e.details;
    }
    if (data is Map && data['success'] == true) {
      // Other devices learn of it through sync; drop it here right away.
      await (AppDatabase.instance.delete(
        AppDatabase.instance.appUsers,
      )..where((u) => u.id.equals(employeeId))).go();
      return;
    }
    if (data is Map) {
      switch (data['code']) {
        case 'wrong_password':
          throw PasswordCheckFailed('The password is not correct.');
        case 'locked':
          throw PasswordCheckFailed(
            'Too many wrong passwords. Try again in 15 minutes.',
          );
        case 'blocked':
          throw EmployeeHasData(_parse(data['blockers']));
      }
      if (data['error'] != null) throw data['error'].toString();
    }
    throw 'Could not delete this employee. Please try again.';
  }
}
