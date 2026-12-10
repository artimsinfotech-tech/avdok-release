import 'package:avdok/all_pages_and_component_tree/People/Users_employee/Common/employee_hierarchy_view.dart';
import 'package:avdok/database/database.dart';
import 'package:avdok/services/hierarchy.dart';
import 'package:flutter_test/flutter_test.dart';

DesignationData _dsg(String id, {List<String> parents = const []}) =>
    DesignationData(
      id: id,
      createdAt: DateTime(2026),
      designationName: id,
      firmId: 'firm',
      reportsToIds: encodeIdList(parents),
      showToAll: false,
      rowDeleted: false,
    );

AppUser _user(
  String id, {
  String? designation,
  List<String> managers = const [],
  bool admin = false,
  bool terminated = false,
}) => AppUser(
  id: id,
  name: id,
  designationId: designation,
  managerIds: encodeIdList(managers),
  isUser: true,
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

void main() {
  // Partner above Associate; Clerk is a separate branch under Partner.
  final designations = [
    _dsg('Partner'),
    _dsg('Associate', parents: ['Partner']),
    _dsg('Clerk', parents: ['Partner']),
  ];
  final admin = _user('Admin', admin: true);
  final partner = _user('Priya', designation: 'Partner', managers: ['Admin']);
  final associate = _user(
    'Arjun',
    designation: 'Associate',
    managers: ['Priya'],
  );
  final peer = _user('Anita', designation: 'Associate', managers: ['Priya']);
  final clerk = _user('Kiran', designation: 'Clerk', managers: ['Priya']);
  final gone = _user('Gopal', designation: 'Partner', terminated: true);
  final noDsg = _user('Nobody');
  final users = [admin, partner, associate, peer, clerk, gone, noDsg];

  String? reason(AppUser user, AppUser target) =>
      EmployeeHierarchyView.reassignBlockReason(
        user: user,
        target: target,
        userGraph: ParentGraph.ofUsers(users),
        designationGraph: ParentGraph.ofDesignations(designations),
        designationsById: {for (final d in designations) d.id: d},
      );

  test('a higher designation or an admin is allowed', () {
    expect(reason(associate, partner), isNull);
    expect(reason(associate, admin), isNull);
    expect(reason(clerk, admin), isNull);
  });

  test('same or unrelated designation is refused', () {
    expect(reason(associate, peer), contains('not in a higher designation'));
    expect(reason(associate, clerk), contains('not in a higher designation'));
  });

  test('someone below is refused (loop)', () {
    expect(reason(partner, associate), contains('is under Priya'));
  });

  test('a terminated manager is refused', () {
    expect(reason(associate, gone), 'Gopal is terminated');
  });

  test('no designation: admins only', () {
    expect(reason(noDsg, admin), isNull);
    expect(reason(noDsg, partner), contains('has no designation'));
  });

  test('admins are not moved', () {
    expect(reason(admin, partner), 'An admin does not report to anyone');
  });
}
