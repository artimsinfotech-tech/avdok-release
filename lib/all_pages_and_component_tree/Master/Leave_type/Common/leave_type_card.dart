import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../Global/Components/logs_view.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';

class LeaveTypeCard extends StatelessWidget {
  final String rowId;
  final String leaveTypeName;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final bool showEdit;
  final bool showDelete;
  final bool isPendingApproval;

  const LeaveTypeCard({
    super.key,
    required this.rowId,
    required this.leaveTypeName,
    this.onEdit,
    this.onDelete,
    this.showEdit = true,
    this.showDelete = true,
    this.isPendingApproval = false,
  });

  void _openLogs(BuildContext context) {
    final title = leaveTypeName.isNotEmpty ? leaveTypeName : 'Leave Type';

    if (!AppBreakpoints.isCompact(context)) {
      showGeneralDialog(
        context: context,
        barrierColor: Colors.black54,
        barrierDismissible: true,
        barrierLabel: 'Logs',
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (context, animation, secondaryAnimation) {
          return Align(
            alignment: Alignment.centerRight,
            child: Material(
              color: Colors.transparent,
              child: LogsView(title: title, rowId: rowId),
            ),
          );
        },
        transitionBuilder: (context, animation, secondaryAnimation, child) {
          return SlideTransition(
            position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
                .animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  ),
                ),
            child: child,
          );
        },
      );
    } else {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.transparent,
        builder: (context) => LogsView(title: title, rowId: rowId),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    final user = Globals.userDetails;
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
      ),
      padding: const EdgeInsets.all(20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              leaveTypeName.isNotEmpty ? leaveTypeName : 'Leave Type',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isAdmin)
                IconButton(
                  onPressed: () => _openLogs(context),
                  icon: Icon(
                    Icons.history,
                    size: 18,
                    color: colorScheme.primary,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: 'View Logs',
                ),
              if (showEdit)
                IconButton(
                  onPressed: isPendingApproval
                      ? () => ToastService.show(
                          'Editing is restricted for this leave type due to a pending approval request.',
                          type: ToastType.error,
                        )
                      : onEdit,
                  icon: Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: isPendingApproval
                        ? colorScheme.outline
                        : colorScheme.primary,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: isPendingApproval ? 'Pending Approval' : 'Edit',
                ),
              if (showDelete)
                IconButton(
                  onPressed: isPendingApproval
                      ? () => ToastService.show(
                          'Deletion is restricted for this leave type due to a pending approval request.',
                          type: ToastType.error,
                        )
                      : onDelete,
                  icon: Icon(
                    Icons.delete_outline,
                    size: 18,
                    color: isPendingApproval
                        ? colorScheme.outline
                        : colorScheme.error,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: isPendingApproval ? 'Pending Approval' : 'Delete',
                ),
            ],
          ),
        ],
      ),
    );
  }
}
