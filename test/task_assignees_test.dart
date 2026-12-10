import 'package:avdok/Global/functions/task_assignees.dart';
import 'package:avdok/database/database.dart';
import 'package:avdok/services/hierarchy.dart';
import 'package:flutter_test/flutter_test.dart';

AppUser _user(
  String id, {
  String? assignedTo,
  List<String>? managers,
  bool? isUser = true,
  bool terminated = false,
  bool admin = false,
}) => AppUser(
  id: id,
  name: 'User $id',
  managerIds: encodeIdList([...?managers, ?assignedTo]),
  isUser: isUser,
  admin: admin,
  adminAdvocate: admin,
  terminated: terminated,
  createdAt: DateTime(2026),
  rowDeleted: false,
  hasEnrolementNo: false,
  firmCreated: true,
  userDetailsCreated: true,
  employeeFirstLogin: false,
  emailVerifiedForEmp: false,
);

List<String> _ids(List<AppUser> users) => users.map((u) => u.id).toList();

void main() {
  // Shape of the real firm that showed an empty "Assign Task To" list: the
  // admin's only direct report has no login, and four people report to two
  // managers whose rows no longer exist.
  final admin = _user('admin', admin: true);
  final firm = [
    admin,
    _user('no-login', assignedTo: 'admin', isUser: false),
    _user('orphan-login', assignedTo: 'gone-1'),
    _user('orphan-no-login', assignedTo: 'gone-1', isUser: false),
    _user('orphan-terminated', assignedTo: 'gone-2', terminated: true),
    _user('orphan-login-2', assignedTo: 'gone-2'),
  ];

  test('admin sees employees whose manager row no longer exists', () {
    expect(_ids(resolveAssignableUsers(firmUsers: firm, currentUser: admin)), [
      'orphan-login',
      'orphan-login-2',
    ]);
  });

  test('a manager without a login does not hide their reports', () {
    final users = [
      admin,
      _user('manager', assignedTo: 'admin', isUser: false),
      _user('report', assignedTo: 'manager'),
      _user('grand-report', assignedTo: 'report'),
    ];
    expect(_ids(resolveAssignableUsers(firmUsers: users, currentUser: admin)), [
      'grand-report',
      'report',
    ]);
  });

  test('terminated managers pass through, terminated users are excluded', () {
    final users = [
      admin,
      _user('ex-manager', assignedTo: 'admin', terminated: true),
      _user('report', assignedTo: 'ex-manager'),
    ];
    expect(_ids(resolveAssignableUsers(firmUsers: users, currentUser: admin)), [
      'report',
    ]);
  });

  test('non-admin only gets their own subtree, never orphans or peers', () {
    final lead = _user('lead', assignedTo: 'admin');
    final users = [
      admin,
      lead,
      _user('mine', assignedTo: 'lead'),
      _user('peer', assignedTo: 'admin'),
      _user('orphan', assignedTo: 'gone'),
    ];
    expect(_ids(resolveAssignableUsers(firmUsers: users, currentUser: lead)), [
      'mine',
    ]);
  });

  test('an employee with two managers is assignable by both', () {
    final lead1 = _user('lead1', assignedTo: 'admin');
    final lead2 = _user('lead2', assignedTo: 'admin');
    final users = [
      admin,
      lead1,
      lead2,
      _user('shared', managers: ['lead1', 'lead2']),
      _user('only1', assignedTo: 'lead1'),
    ];
    expect(_ids(resolveAssignableUsers(firmUsers: users, currentUser: lead1)), [
      'only1',
      'shared',
    ]);
    expect(_ids(resolveAssignableUsers(firmUsers: users, currentUser: lead2)), [
      'shared',
    ]);
  });

  test('a cycle in assigned_to does not loop forever', () {
    final a = _user('a', assignedTo: 'b', admin: true);
    final users = [a, _user('b', assignedTo: 'a')];
    expect(_ids(resolveAssignableUsers(firmUsers: users, currentUser: a)), [
      'b',
    ]);
  });
}
