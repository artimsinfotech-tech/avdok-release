import 'package:material_ui/material_ui.dart';

import '../../../../../database/database.dart';
import '../../../../../database/local_to_cloud.dart';
import '../../../../../Global/toast/toast_service.dart';
import '../../../../../Global/Components/confirmation_dialog.dart';

/// Resets employee-specific permissions back to designation-based permissions
/// Shows a confirmation dialog before proceeding
/// Returns true if permissions were successfully reset, false otherwise
Future<bool> removeEmployeeSpecificPermissions({
  required BuildContext context,
  required String? userId,
}) async {
  if (userId == null) return false;

  final confirmed = await ConfirmationDialog.show(
    context: context,
    title: 'Reset Permissions',
    message:
        'This will remove all specific permissions assigned to this user and fall back to designation-based permissions. Are you sure?',
    confirmText: 'Reset Permissions',
    cancelText: 'Cancel',
    isDestructive: true,
    icon: Icons.warning_amber_rounded,
    onConfirm: () {},
  );

  if (confirmed != true) return false;

  final db = AppDatabase.instance;

  try {
    // Get all employee-specific permissions
    final permissions = await (db.select(
      db.permissions,
    )..where((t) => t.empId.equals(userId))).get();

    if (permissions.isEmpty) {
      if (context.mounted) {
        ToastService.show(
          'No employee-specific permissions found',
          type: ToastType.success,
        );
      }
      return false;
    }

    // Create delete operations for each permission
    final ops = permissions.map((perm) {
      return SyncOp(
        tableName: 'permissions',
        data: {'id': perm.id},
        type: SyncType.delete,
      );
    }).toList();

    // Sync deletions to cloud
    await LocalToCloud.syncData(ops: ops);

    if (context.mounted) {
      ToastService.show(
        'Permissions reset to designation-based',
        type: ToastType.success,
      );
    }

    return true;
  } catch (e) {
    if (context.mounted) {
      ToastService.show(
        'Failed to reset permissions: $e',
        type: ToastType.error,
      );
    }
    return false;
  }
}
