import 'dart:convert';
import 'package:drift/drift.dart';
import '../../database/database.dart';
import '../../services/globals.dart';

Future<bool> checkCanUserManageAnyApproval() async {
  final user = Globals.userDetails;
  if (user == null) return false;
  if (user.admin == true ||
      user.adminAdvocate == true ||
      user.designationId == null) {
    return true;
  }

  final dsgId = user.designationId;
  final empId = user.userId;
  final db = AppDatabase.instance;

  final rows =
      await (db.select(db.permissions)
            ..where(
              (t) => Expression.and([
                t.dsgId.equals(dsgId!),
                Expression.or([
                  t.empId.isNull(),
                  if (empId != null) t.empId.equals(empId),
                ]),
                Expression.or([
                  t.rowDeleted.equals(false),
                  t.rowDeleted.isNull(),
                ]),
              ]),
            )
            ..orderBy([
              (t) => OrderingTerm.desc(t.updatedAt),
              (t) => OrderingTerm.desc(t.createdAt),
            ]))
          .get();

  if (rows.isEmpty) return false;

  final empRow = empId != null
      ? rows.where((r) => r.empId == empId).firstOrNull
      : null;
  final dsgRow = rows
      .where((r) => r.empId == null || r.empId!.isEmpty)
      .firstOrNull;

  final sourceRow = empRow ?? dsgRow;
  if (sourceRow == null) return false;

  final managesApproval = sourceRow.managesApproval;
  if (managesApproval.isEmpty || managesApproval == '[]') return false;

  try {
    final decoded = jsonDecode(managesApproval);
    if (decoded is List && decoded.isNotEmpty) return true;
  } catch (_) {}

  return false;
}
