import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../database/database.dart';
import '../database/local_to_cloud.dart';
import '../database/sync_to_drift_and_subscribe.dart' show SyncOnDemand;
import 'globals.dart';

class AttendanceService {
  static final AppDatabase _db = AppDatabase.instance;

  /// Stream all attendance records for the current firm, optionally filtered by date.
  static Stream<List<AttendanceData>> streamAttendance({DateTime? date}) {
    final firmId = Globals.firmDetails?.id;
    final query = _db.select(_db.attendance)
      ..where((t) => t.rowDeleted.equals(false));

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }
    if (date != null) {
      final start = DateTime(date.year, date.month, date.day);
      final end = start.add(const Duration(days: 1));
      query.where(
        (t) =>
            t.date.isBiggerOrEqualValue(start) & t.date.isSmallerThanValue(end),
      );
      return SyncOnDemand.afterEnsure(
        SyncOnDemand.ensureRange('attendance', start, end),
        query.watch,
      );
    }
    return SyncOnDemand.afterEnsure(
      SyncOnDemand.ensureAll('attendance'),
      query.watch,
    );
  }

  /// Stream all attendance records for the current firm within a date range.
  static Stream<List<AttendanceData>> streamAttendanceRange(
    DateTime from,
    DateTime to,
  ) {
    final firmId = Globals.firmDetails?.id;
    final query = _db.select(_db.attendance)
      ..where((t) => t.rowDeleted.equals(false))
      ..where(
        (t) =>
            t.date.isBiggerOrEqualValue(from) & t.date.isSmallerThanValue(to),
      );

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }
    // Partial sync: only recent months come with the first download.
    return SyncOnDemand.afterEnsure(
      SyncOnDemand.ensureRange('attendance', from, to),
      query.watch,
    );
  }

  /// Stream attendance records for a specific employee.
  static Stream<List<AttendanceData>> streamEmployeeAttendance(
    String employeeId,
  ) {
    final firmId = Globals.firmDetails?.id;
    final query = _db.select(_db.attendance)
      ..where(
        (t) => t.rowDeleted.equals(false) & t.employeeId.equals(employeeId),
      );

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }
    // Partial sync: the employee's whole history, fetched once.
    return SyncOnDemand.afterEnsure(
      SyncOnDemand.ensureWhere('attendance', 'employee_id', employeeId),
      query.watch,
    );
  }

  /// Mark an employee as present for a given date.
  static Future<void> markPresent({
    required String employeeId,
    required DateTime date,
    double? latitude,
    double? longitude,
    String? locationAddress,
    String? message,
  }) async {
    final firmId = Globals.firmDetails?.id;
    final start = DateTime(date.year, date.month, date.day);
    final now = DateTime.now();
    final id = const Uuid().v4();
    await LocalToCloud.syncData(
      ops: [
        SyncOp(
          tableName: 'attendance',
          type: SyncType.insert,
          action: 'attendance_mark_present',
          description: 'Marked present by admin',
          data: {
            'id': id,
            'created_at': now.toUtc().toIso8601String(),
            'employee_id': employeeId,
            'firm_id': firmId ?? '',
            'date': start.toIso8601String(),
            'check_in_latitude': latitude,
            'check_in_longitude': longitude,
            'check_in_location_address': locationAddress,
            // ignore: use_null_aware_elements
            if (message != null) 'message': message,
            'row_deleted': false,
            'marked_by_id': Globals.userDetails?.id,
          },
        ),
      ],
    );
  }

  /// Soft-delete an attendance row by id (marks it absent).
  static Future<void> markAbsent({required String attendanceId}) async {
    await LocalToCloud.syncData(
      ops: [
        SyncOp(
          tableName: 'attendance',
          type: SyncType.update,
          action: 'attendance_mark_absent',
          description: 'Marked absent by admin',
          data: {
            'id': attendanceId,
            'row_deleted': true,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
        ),
      ],
    );
  }
}
