import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../Global/Components/logs_view.dart';
import '../../../../Global/functions/whatsapp_share.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/send_whatsapp_dialog.dart'
    show kWhatsAppGreen, kWhatsAppIcon;
import '../../../../services/globals.dart';

/// The case an invoice is tagged to, as the card shows it.
class InvoiceCardCase {
  /// "Case No: …" or "Diary No: …" (whichever the case has).
  final String reference;
  final String applicant;
  final String respondent;

  /// Which side is our client (gets the star): 'Applicant', 'Respondent' or null.
  final String? ourSide;

  const InvoiceCardCase({
    required this.reference,
    required this.applicant,
    required this.respondent,
    this.ourSide,
  });
}

class InvoiceCard extends StatelessWidget {
  final String date;
  final String invoiceNumber;
  final String clientName;
  final String payingStatus;
  final String paymentMethod;
  final String amount;
  final int serviceCount;
  final String invoiceId;
  final VoidCallback? onTap;
  final VoidCallback? onPrint;
  final VoidCallback? onEmail;
  final VoidCallback? onWhatsApp;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final bool showEdit;
  final bool showDelete;
  final bool isPendingApproval;

  /// Shown as a tag block when the invoice is tagged to a case.
  final InvoiceCardCase? caseTag;

  /// When true the card fills the height it is given (e.g. inside an
  /// `IntrinsicHeight` row, so every card takes the tallest card's height)
  /// and the action buttons stay pinned to the bottom.
  final bool fillHeight;

  /// Forces the wide/compact layout instead of measuring with a
  /// `LayoutBuilder`. Required when the card sits inside an `IntrinsicHeight`
  /// (a `LayoutBuilder` cannot report intrinsic sizes).
  final bool? isWideCardOverride;

  const InvoiceCard({
    super.key,
    required this.date,
    required this.invoiceNumber,
    required this.clientName,
    required this.payingStatus,
    required this.paymentMethod,
    required this.amount,
    required this.serviceCount,
    required this.invoiceId,
    this.onTap,
    this.onPrint,
    this.onEmail,
    this.onWhatsApp,
    this.onEdit,
    this.onDelete,
    this.showEdit = true,
    this.showDelete = true,
    this.isPendingApproval = false,
    this.caseTag,
    this.fillHeight = false,
    this.isWideCardOverride,
  });

  Color _statusColor(String status) {
    switch (status.toLowerCase()) {
      case 'paid':
        return const Color(0xFF4CAF50);
      case 'unpaid':
        return const Color(0xFFF44336);
      case 'partial':
        return const Color(0xFFFF9800);
      default:
        return const Color(0xFF9E9E9E);
    }
  }

  Widget _buildCaseTag(
    InvoiceCardCase tag,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    Widget party(String name, bool ours) => Flexible(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              name,
              style: textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface.withValues(alpha: 0.85),
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (ours) ...[
            const SizedBox(width: 3),
            Icon(Icons.star_rounded, size: 14, color: Colors.amber.shade700),
          ],
        ],
      ),
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.tertiary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.tertiary.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.gavel_rounded, size: 13, color: colorScheme.tertiary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  tag.reference,
                  style: textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.tertiary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              party(tag.applicant, tag.ourSide == 'Applicant'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  'vs',
                  style: textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ),
              party(tag.respondent, tag.ourSide == 'Respondent'),
            ],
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

    final user = Globals.userDetails;
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    final override = isWideCardOverride;
    if (override != null) {
      return _buildCard(context, override, colorScheme, textTheme, isAdmin);
    }
    return LayoutBuilder(
      builder: (context, constraints) => _buildCard(
        context,
        constraints.maxWidth >= AppBreakpoints.compact,
        colorScheme,
        textTheme,
        isAdmin,
      ),
    );
  }

  Widget _buildCard(
    BuildContext context,
    bool isWideCard,
    ColorScheme colorScheme,
    TextTheme textTheme,
    bool isAdmin,
  ) {
    {
      {
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: onTap,
            child: Container(
              decoration: BoxDecoration(
                color: colorScheme.outline.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 0.8),
                ),
              ),
              padding: EdgeInsets.only(left: 18, top: 16, right: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: fillHeight ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  // Top Row: Invoice Number + Status Badge
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          invoiceNumber,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: colorScheme.onSurface,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          paymentMethod,
                          style: textTheme.labelSmall?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: _statusColor(
                            payingStatus,
                          ).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          payingStatus,
                          style: textTheme.labelSmall?.copyWith(
                            color: _statusColor(payingStatus),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Date
                  Row(
                    children: [
                      Icon(
                        Icons.calendar_today_rounded,
                        size: 14,
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        date,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Client Name
                  Row(
                    children: [
                      Icon(
                        Icons.person_outline_rounded,
                        size: 14,
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          clientName,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurface.withValues(alpha: 0.8),
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  if (caseTag != null) ...[
                    const SizedBox(height: 10),
                    _buildCaseTag(caseTag!, colorScheme, textTheme),
                  ],
                  const SizedBox(height: 12),

                  // Amount & Services Row
                  Row(
                    children: [
                      // Amount
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Amount',
                            style: textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.45,
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            amount,
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      // Services Count
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            'Services',
                            style: textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.45,
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$serviceCount',
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (fillHeight) const Spacer(),

                  // Divider
                  Divider(
                    height: 1,
                    color: colorScheme.outline.withValues(alpha: 0.5),
                  ),
                  if (isWideCard) const SizedBox(height: 10),

                  // Action Buttons Row
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (isAdmin)
                        IconButton(
                          onPressed: () {
                            if (!Globals.checkInternetWithToast()) return;
                            if (!AppBreakpoints.isCompact(context)) {
                              showGeneralDialog(
                                context: context,
                                barrierColor: Colors.black54,
                                barrierDismissible: true,
                                barrierLabel: 'Logs',
                                transitionDuration: const Duration(
                                  milliseconds: 300,
                                ),
                                pageBuilder:
                                    (context, animation, secondaryAnimation) {
                                      return Align(
                                        alignment: Alignment.centerRight,
                                        child: Material(
                                          color: Colors.transparent,
                                          child: LogsView(
                                            title: invoiceNumber,
                                            rowId: invoiceId,
                                          ),
                                        ),
                                      );
                                    },
                                transitionBuilder:
                                    (
                                      context,
                                      animation,
                                      secondaryAnimation,
                                      child,
                                    ) {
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
                                builder: (context) => LogsView(
                                  title: invoiceNumber,
                                  rowId: invoiceId,
                                ),
                              );
                            }
                          },
                          icon: Icon(
                            Icons.history,
                            size: 20,
                            color: colorScheme.primary,
                          ),
                          tooltip: 'View Logs',
                          style: ButtonStyle(
                            padding: WidgetStateProperty.all(
                              const EdgeInsets.all(8),
                            ),
                            overlayColor: WidgetStateProperty.resolveWith((
                              states,
                            ) {
                              if (states.contains(WidgetState.hovered)) {
                                return colorScheme.primary.withValues(
                                  alpha: 0.1,
                                );
                              }
                              return null;
                            }),
                          ),
                        ),
                      if (onWhatsApp != null && WhatsAppShare.isSupported)
                        IconButton(
                          onPressed: onWhatsApp,
                          icon: const Icon(
                            kWhatsAppIcon,
                            size: 20,
                            color: kWhatsAppGreen,
                          ),
                          tooltip: 'Send via WhatsApp',
                          style: ButtonStyle(
                            padding: WidgetStateProperty.all(
                              const EdgeInsets.all(8),
                            ),
                          ),
                        ),
                      IconButton(
                        onPressed: () {
                          if (!Globals.checkInternetWithToast()) return;
                          onEmail?.call();
                        },
                        icon: Icon(
                          Icons.email_rounded,
                          size: 20,
                          color: colorScheme.primary,
                        ),
                        tooltip: 'Email',
                        style: ButtonStyle(
                          padding: WidgetStateProperty.all(
                            const EdgeInsets.all(8),
                          ),
                          overlayColor: WidgetStateProperty.resolveWith((
                            states,
                          ) {
                            if (states.contains(WidgetState.hovered)) {
                              return colorScheme.primary.withValues(alpha: 0.1);
                            }
                            return null;
                          }),
                        ),
                      ),
                      IconButton(
                        onPressed: () {
                          if (!Globals.checkInternetWithToast()) return;
                          onPrint?.call();
                        },
                        icon: Icon(
                          Icons.print_rounded,
                          size: 20,
                          color: colorScheme.primary,
                        ),
                        tooltip: 'Print',
                        style: ButtonStyle(
                          padding: WidgetStateProperty.all(
                            const EdgeInsets.all(8),
                          ),
                          overlayColor: WidgetStateProperty.resolveWith((
                            states,
                          ) {
                            if (states.contains(WidgetState.hovered)) {
                              return colorScheme.primary.withValues(alpha: 0.1);
                            }
                            return null;
                          }),
                        ),
                      ),
                      if (showEdit)
                        IconButton(
                          onPressed: () {
                            if (!Globals.checkInternetWithToast()) return;
                            if (isPendingApproval) {
                              ToastService.show(
                                'Editing is restricted for this invoice due to a pending approval request.',
                                type: ToastType.error,
                              );
                            } else {
                              onEdit?.call();
                            }
                          },
                          mouseCursor: isPendingApproval
                              ? SystemMouseCursors.basic
                              : SystemMouseCursors.click,
                          icon: Icon(
                            Icons.edit_outlined,
                            size: 20,
                            color: isPendingApproval
                                ? colorScheme.outline
                                : colorScheme.primary,
                          ),
                          tooltip: isPendingApproval
                              ? 'Pending Approval'
                              : 'Edit',
                          style: ButtonStyle(
                            padding: WidgetStateProperty.all(
                              const EdgeInsets.all(8),
                            ),
                            overlayColor: WidgetStateProperty.resolveWith((
                              states,
                            ) {
                              if (states.contains(WidgetState.hovered) &&
                                  !isPendingApproval) {
                                return colorScheme.primary.withValues(
                                  alpha: 0.1,
                                );
                              }
                              return null;
                            }),
                          ),
                        ),
                      if (showDelete)
                        IconButton(
                          onPressed: () {
                            if (!Globals.checkInternetWithToast()) return;
                            if (isPendingApproval) {
                              ToastService.show(
                                'Deletion is restricted for this invoice due to a pending approval request.',
                                type: ToastType.error,
                              );
                            } else {
                              onDelete?.call();
                            }
                          },
                          mouseCursor: isPendingApproval
                              ? SystemMouseCursors.basic
                              : SystemMouseCursors.click,
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                            color: isPendingApproval
                                ? colorScheme.outline
                                : colorScheme.error,
                          ),
                          tooltip: isPendingApproval
                              ? 'Pending Approval'
                              : 'Delete',
                          style: ButtonStyle(
                            padding: WidgetStateProperty.all(
                              const EdgeInsets.all(8),
                            ),
                            overlayColor: WidgetStateProperty.resolveWith((
                              states,
                            ) {
                              if (states.contains(WidgetState.hovered) &&
                                  !isPendingApproval) {
                                return colorScheme.error.withValues(alpha: 0.1);
                              }
                              return null;
                            }),
                          ),
                        ),
                    ],
                  ),
                  if (isWideCard) const SizedBox(height: 10),
                ],
              ),
            ),
          ),
        );
      }
    }
  }
}
