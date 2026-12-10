import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/Components/logs_view.dart';

class ServiceCard extends StatelessWidget {
  final String rowId;
  final String serviceName;
  final double? amount;
  final int? gst;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final bool showEdit;
  final bool showDelete;
  final bool isPendingApproval;

  const ServiceCard({
    super.key,
    required this.rowId,
    required this.serviceName,
    this.amount,
    this.gst,
    this.onEdit,
    this.onDelete,
    this.showEdit = true,
    this.showDelete = true,
    this.isPendingApproval = false,
  });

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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  serviceName,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
                if (amount != null) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(
                        '\u20B9${amount!.toStringAsFixed(2)}',
                        style: textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'GST: ${gst ?? 0}%',
                          style: textTheme.labelSmall?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isAdmin)
                IconButton(
                  onPressed: () {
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
                              child: LogsView(title: serviceName, rowId: rowId),
                            ),
                          );
                        },
                        transitionBuilder:
                            (context, animation, secondaryAnimation, child) {
                              return SlideTransition(
                                position:
                                    Tween<Offset>(
                                      begin: const Offset(1, 0),
                                      end: Offset.zero,
                                    ).animate(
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
                        builder: (context) =>
                            LogsView(title: serviceName, rowId: rowId),
                      );
                    }
                  },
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
                          'Editing is restricted for this service due to a pending approval request.',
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
                          'Deletion is restricted for this service due to a pending approval request.',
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
