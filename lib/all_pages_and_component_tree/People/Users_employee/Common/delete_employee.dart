import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../database/database.dart';
import '../../../../services/employee_deletion.dart';
import '../../../../services/globals.dart';
import '../../../Encryption/e2ee_account_sections.dart';

/// Whether the signed-in user may delete [employee]: an admin, for a
/// terminated user or an employee who is not a user (so, without a sign-in),
/// who is not themselves and not the firm owner. The server checks the same
/// again.
bool canDeleteEmployee(AppUser employee) {
  final me = Globals.userDetails;
  final isAdmin = me != null && (me.admin == true || me.adminAdvocate == true);
  if (!isAdmin) return false;
  if (!employee.terminated && employee.isUser == true) return false;
  if (employee.id == me.id) return false;
  final authId = employee.userId;
  if (authId != null && authId.isNotEmpty) {
    if (authId == Supabase.instance.client.auth.currentUser?.id) return false;
    final owner = Globals.firmDetails?.ownerId;
    if (owner != null && owner == authId) return false;
  }
  return true;
}

/// "Delete Employee" in User Settings, shown by [canDeleteEmployee].
///
/// 1. A confirmation dialog.
/// 2. If anything is still attached to the employee (cases, tasks, leaves,
///    loans, payroll ...), a dialog names those sections and nothing is
///    deleted: clear them first.
/// 3. Otherwise the admin enters their password, and the employee is deleted
///    for good.
class DeleteEmployeeButton extends StatefulWidget {
  const DeleteEmployeeButton({
    super.key,
    required this.employee,
    this.onDeleted,
  });

  final AppUser employee;

  /// Called after the employee was deleted (to close their details).
  final VoidCallback? onDeleted;

  @override
  State<DeleteEmployeeButton> createState() => _DeleteEmployeeButtonState();
}

class _DeleteEmployeeButtonState extends State<DeleteEmployeeButton> {
  bool _checking = false;

  String get _name {
    final trimmed = widget.employee.name?.trim() ?? '';
    return trimmed.isEmpty ? 'this employee' : '"$trimmed"';
  }

  Future<void> _showBlocked(List<EmployeeDataBlocker> blockers) {
    final lines = blockers.map((b) => '•  ${b.label}').join('\n');
    return ConfirmationDialog.show(
      context: context,
      title: 'Cannot delete employee',
      message:
          '$_name still has data in these sections:\n\n$lines\n\n'
          'Delete or reassign that data first, then delete the employee.',
      icon: Icons.block_rounded,
      confirmText: 'OK',
      showCancelButton: false,
      isDestructive: true,
      onConfirm: () {},
    );
  }

  Future<void> _start() async {
    if (_checking || !Globals.checkInternetWithToast()) return;
    final employee = widget.employee;

    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Employee',
      message:
          'Delete $_name permanently? This cannot be undone. If anything is '
          'still connected to them (cases, tasks, leaves, loans, payroll...) '
          'it will be listed and nothing will be deleted.',
      icon: Icons.delete_outline_rounded,
      confirmText: 'Delete',
      isDestructive: true,
      onConfirm: () {},
    );
    if (confirmed != true || !mounted) return;

    setState(() => _checking = true);
    List<EmployeeDataBlocker> blockers;
    try {
      blockers = await EmployeeDeletion.blockers(employee.id);
    } catch (e) {
      debugPrint('DeleteEmployee: blocker check failed: $e');
      if (mounted) setState(() => _checking = false);
      ToastService.show(
        'Could not check this employee. Please try again.',
        type: ToastType.error,
      );
      return;
    }
    if (!mounted) return;
    setState(() => _checking = false);

    if (blockers.isNotEmpty) {
      await _showBlocked(blockers);
      return;
    }

    final done = await confirmWithPassword(
      context,
      icon: Icons.delete_forever_outlined,
      title: 'Delete Employee',
      message:
          'Enter your password to permanently delete $_name. This cannot be '
          'undone.',
      actionLabel: 'Delete',
      destructive: true,
      action: (password) =>
          EmployeeDeletion.delete(employeeId: employee.id, password: password),
    );
    if (!done) return;
    ToastService.show('Employee deleted', type: ToastType.success);
    widget.onDeleted?.call();
  }

  @override
  Widget build(BuildContext context) {
    // Same look as the other elevated buttons (e.g. "Create as User"), full
    // width: the delete-confirmation dialog's red fill (theme error), white
    // text and icon in both themes.
    final cs = Theme.of(context).colorScheme;
    final fill = cs.error;
    const onFill = Colors.white;
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: fill,
          foregroundColor: onFill,
          disabledBackgroundColor: fill.withValues(alpha: 0.6),
          disabledForegroundColor: onFill,
          enabledMouseCursor: SystemMouseCursors.click,
        ),
        icon: _checking
            ? SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: onFill,
                ),
              )
            : const Icon(Icons.delete_outline_rounded, size: 16),
        label: Text(_checking ? 'Checking...' : 'Delete Employee'),
        onPressed: _checking ? null : _start,
      ),
    );
  }
}
