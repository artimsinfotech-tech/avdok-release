import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../Global/toast/toast_service.dart';

class ClientCard extends StatelessWidget {
  final String id;
  final String name;
  final String? email;
  final String? address;
  final String? state;
  final bool isOrganization;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onViewLogs;
  final bool showEdit;
  final bool showDelete;
  final bool showLogs;
  final bool isPendingApproval;
  final bool showRefFirmHeader;
  final String? clientSource;
  final String? refFirmName;
  final String? refFirmAddress;
  final String? balance;

  const ClientCard({
    super.key,
    required this.id,
    required this.name,
    this.email,
    this.address,
    this.state,
    required this.isOrganization,
    required this.isSelected,
    required this.onTap,
    this.onEdit,
    this.onDelete,
    this.onViewLogs,
    this.showEdit = false,
    this.showDelete = false,
    this.showLogs = false,
    this.isPendingApproval = false,
    this.showRefFirmHeader = false,
    this.clientSource,
    this.refFirmName,
    this.refFirmAddress,
    this.balance,
  });

  bool _isValid(String? value) {
    if (value == null) return false;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.toUpperCase() == 'N/A') return false;
    return true;
  }

  Widget _buildOutstandingTag(BuildContext context) {
    final amount = double.tryParse(balance ?? '');
    if (amount == null || amount == 0) return const SizedBox.shrink();
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isNegative = amount < 0;
    final color = isNegative ? colorScheme.error : Colors.green;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isNegative
                ? Icons.arrow_upward_rounded
                : Icons.arrow_downward_rounded,
            size: 12,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            '₹${amount.abs().toStringAsFixed(0)}',
            style: textTheme.bodySmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isLight = theme.brightness == Brightness.light;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < AppBreakpoints.compact;

        return InkWell(
          onTap: onTap,
          mouseCursor: SystemMouseCursors.click,
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isCompact
                  ? colorScheme.outline.withValues(alpha: 0.4)
                  : (isLight
                        ? const Color.fromARGB(255, 230, 229, 229)
                        : const Color.fromARGB(255, 19, 19, 19)),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isSelected
                    ? colorScheme.tertiary
                    : colorScheme.outline.withValues(alpha: 0.8),
                width: isSelected ? 2 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 28,
                      backgroundColor: colorScheme.primary.withValues(
                        alpha: 0.1,
                      ),
                      child: Icon(
                        isOrganization
                            ? Icons.business_rounded
                            : Icons.person_rounded,
                        color: colorScheme.primary,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child:
                                    showRefFirmHeader &&
                                        clientSource == 'Referred' &&
                                        _isValid(refFirmName)
                                    ? Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            refFirmName!,
                                            style: textTheme.titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 2),
                                          Row(
                                            children: [
                                              Text(
                                                'Client Name: ',
                                                style: textTheme.bodySmall
                                                    ?.copyWith(
                                                      color: colorScheme
                                                          .onSurfaceVariant,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                              Flexible(
                                                child: Text(
                                                  name,
                                                  style: textTheme.bodySmall
                                                      ?.copyWith(
                                                        color: colorScheme
                                                            .onSurfaceVariant,
                                                      ),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                            ],
                                          ),
                                          if (_isValid(refFirmAddress)) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              refFirmAddress!,
                                              style: textTheme.bodySmall
                                                  ?.copyWith(
                                                    color: colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ],
                                      )
                                    : Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            name,
                                            style: textTheme.titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                          ),
                                          if (_isValid(address)) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              address!,
                                              style: textTheme.bodySmall
                                                  ?.copyWith(
                                                    color: colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ],
                                      ),
                              ),
                              _buildOutstandingTag(context),
                            ],
                          ),
                          if (_isValid(email)) ...[
                            const SizedBox(height: 4),
                            Text(
                              email!,
                              style: textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurfaceVariant.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              if (isCompact)
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isOrganization
                                              ? Colors.blue.withValues(
                                                  alpha: 0.1,
                                                )
                                              : Colors.green.withValues(
                                                  alpha: 0.1,
                                                ),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: isOrganization
                                                ? Colors.blue.withValues(
                                                    alpha: 0.3,
                                                  )
                                                : Colors.green.withValues(
                                                    alpha: 0.3,
                                                  ),
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              isOrganization
                                                  ? Icons.business_outlined
                                                  : Icons.person_outline,
                                              size: 14,
                                              color: isOrganization
                                                  ? Colors.blue.shade700
                                                  : Colors.green.shade700,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              isOrganization
                                                  ? 'Organization'
                                                  : 'Individual',
                                              style: textTheme.bodySmall
                                                  ?.copyWith(
                                                    color: isOrganization
                                                        ? Colors.blue.shade700
                                                        : Colors.green.shade700,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (_isValid(clientSource) &&
                                          clientSource == 'Referred') ...[
                                        const SizedBox(height: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.orange.withValues(
                                              alpha: 0.1,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                            border: Border.all(
                                              color: Colors.orange.withValues(
                                                alpha: 0.3,
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.handshake_outlined,
                                                size: 14,
                                                color: Colors.orange.shade700,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Referred',
                                                style: textTheme.bodySmall
                                                    ?.copyWith(
                                                      color: Colors
                                                          .orange
                                                          .shade700,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                      if (_isValid(state)) ...[
                                        const SizedBox(height: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colorScheme.primaryContainer
                                                .withValues(alpha: 0.2),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.location_on_outlined,
                                                size: 14,
                                                color: colorScheme.primary,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                state!,
                                                style: textTheme.bodySmall
                                                    ?.copyWith(
                                                      color:
                                                          colorScheme.primary,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                      // Action buttons moved below (see bottom row)
                                    ],
                                  ),
                                )
                              else
                                Expanded(
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isOrganization
                                              ? Colors.blue.withValues(
                                                  alpha: 0.1,
                                                )
                                              : Colors.green.withValues(
                                                  alpha: 0.1,
                                                ),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: isOrganization
                                                ? Colors.blue.withValues(
                                                    alpha: 0.3,
                                                  )
                                                : Colors.green.withValues(
                                                    alpha: 0.3,
                                                  ),
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              isOrganization
                                                  ? Icons.business_outlined
                                                  : Icons.person_outline,
                                              size: 14,
                                              color: isOrganization
                                                  ? Colors.blue.shade700
                                                  : Colors.green.shade700,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              isOrganization
                                                  ? 'Organization'
                                                  : 'Individual',
                                              style: textTheme.bodySmall
                                                  ?.copyWith(
                                                    color: isOrganization
                                                        ? Colors.blue.shade700
                                                        : Colors.green.shade700,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (_isValid(clientSource) &&
                                          clientSource == 'Referred')
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.orange.withValues(
                                              alpha: 0.1,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                            border: Border.all(
                                              color: Colors.orange.withValues(
                                                alpha: 0.3,
                                              ),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.handshake_outlined,
                                                size: 14,
                                                color: Colors.orange.shade700,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Referred',
                                                style: textTheme.bodySmall
                                                    ?.copyWith(
                                                      color: Colors
                                                          .orange
                                                          .shade700,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      if (_isValid(state))
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colorScheme.primaryContainer
                                                .withValues(alpha: 0.2),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.location_on_outlined,
                                                size: 14,
                                                color: colorScheme.primary,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                state!,
                                                style: textTheme.bodySmall
                                                    ?.copyWith(
                                                      color:
                                                          colorScheme.primary,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          if (!showRefFirmHeader &&
                              clientSource == 'Referred' &&
                              (_isValid(refFirmName) ||
                                  _isValid(refFirmAddress))) ...[
                            const SizedBox(height: 16),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.orange.withValues(alpha: 0.05),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: Colors.orange.withValues(alpha: 0.15),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.business_center_rounded,
                                        size: 14,
                                        color: Colors.orange.shade700,
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        'REFERRED FIRM',
                                        style: textTheme.labelSmall?.copyWith(
                                          color: Colors.orange.shade800,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.2,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (_isValid(refFirmName)) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      refFirmName!,
                                      style: textTheme.bodyMedium?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                  ],
                                  if (_isValid(refFirmAddress)) ...[
                                    if (!_isValid(refFirmName))
                                      const SizedBox(height: 8),
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        refFirmAddress!,
                                        style: textTheme.bodySmall?.copyWith(
                                          color: colorScheme.onSurfaceVariant
                                              .withValues(alpha: 0.6),
                                          fontStyle: FontStyle.italic,
                                          height: 1.3,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                // Action buttons full-width below, separated by a divider.
                if ((onViewLogs != null && showLogs) ||
                    (showEdit && onEdit != null) ||
                    (showDelete && onDelete != null)) ...[
                  const SizedBox(height: 12),
                  Divider(
                    height: 1,
                    color: colorScheme.outline.withValues(alpha: 0.5),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    mainAxisSize: MainAxisSize.max,
                    children: [
                      // Logs Button
                      if (onViewLogs != null && showLogs)
                        IconButton(
                          onPressed: onViewLogs,
                          icon: const Icon(Icons.history_outlined, size: 20),
                          tooltip: 'View Logs',
                          style: IconButton.styleFrom(
                            foregroundColor: colorScheme.onSurfaceVariant,
                            padding: const EdgeInsets.all(8),
                          ),
                        ),
                      // Edit Button
                      if (showEdit && onEdit != null)
                        IconButton(
                          onPressed: isPendingApproval
                              ? () => ToastService.show(
                                  'Editing is restricted for this client due to a pending approval request.',
                                  type: ToastType.error,
                                )
                              : onEdit,
                          icon: Icon(
                            Icons.edit_outlined,
                            size: 20,
                            color: isPendingApproval
                                ? colorScheme.outline
                                : colorScheme.primary,
                          ),
                          tooltip: isPendingApproval
                              ? 'Pending Approval'
                              : 'Edit Client',
                          style: IconButton.styleFrom(
                            padding: const EdgeInsets.all(8),
                          ),
                        ),
                      // Delete Button
                      if (showDelete && onDelete != null)
                        IconButton(
                          onPressed: isPendingApproval
                              ? () => ToastService.show(
                                  'Deletion is restricted for this client due to a pending approval request.',
                                  type: ToastType.error,
                                )
                              : onDelete,
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                            color: isPendingApproval
                                ? colorScheme.outline
                                : colorScheme.error,
                          ),
                          tooltip: isPendingApproval
                              ? 'Pending Approval'
                              : 'Delete Client',
                          style: IconButton.styleFrom(
                            padding: const EdgeInsets.all(8),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
