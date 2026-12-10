import 'package:material_ui/material_ui.dart';

/// A styled icon button for use in [SectionCard.headerActions].
/// Matches the header action style used in report cards.
class SectionCardActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color? color;

  const SectionCardActionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final effectiveColor = color ?? cs.tertiary;
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onPressed,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: effectiveColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: effectiveColor.withValues(alpha: 0.2)),
            ),
            child: Icon(icon, size: 18, color: effectiveColor),
          ),
        ),
      ),
    );
  }
}

///
/// Reads theme from context — no colorScheme/textTheme params needed.
///
/// Use [headerActions] to place arbitrary widgets (dropdowns, icon buttons, etc.)
/// to the right of the title. Alternatively use the convenience [onEdit] and
/// [onAction] shortcuts which build styled icon/label buttons automatically.
class SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;

  /// Optional widget rendered in place of [title] (e.g. a title with an
  /// inline badge right beside the text). Takes precedence over [title].
  final Widget? titleWidget;

  // Convenience action shortcuts (mirrors UserDetailsSectionCard API)
  final VoidCallback? onEdit;
  final VoidCallback? onAction;
  final String? actionTooltip;
  final IconData? actionIcon;
  final String? actionLabel;

  // A single pre-built action widget (e.g. a status button) placed right of the title.
  // Takes precedence over onEdit/onAction convenience buttons when provided.
  final Widget? actionWidget;

  // Arbitrary header widgets (dropdowns, custom buttons, etc.)
  final List<Widget> headerActions;

  const SectionCard({
    super.key,
    required this.title,
    required this.icon,
    required this.children,
    this.titleWidget,
    this.onEdit,
    this.onAction,
    this.actionTooltip,
    this.actionIcon,
    this.actionLabel,
    this.actionWidget,
    this.headerActions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final bool hasActions =
        actionWidget != null ||
        onEdit != null ||
        onAction != null ||
        headerActions.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outline.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: cs.tertiary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child:
                    titleWidget ??
                    Text(
                      title,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
              ),
              const SizedBox(width: 8),
              if (hasActions) ...[
                // Pre-built actionWidget takes precedence
                if (actionWidget != null)
                  actionWidget!
                else ...[
                  // Arbitrary header widgets
                  ...headerActions,
                  // Convenience onAction button
                  if (onAction != null) ...[
                    if (headerActions.isNotEmpty) const SizedBox(width: 4),
                    if (actionLabel != null)
                      OutlinedButton.icon(
                        onPressed: onAction,
                        icon: Icon(
                          actionIcon ?? Icons.settings_backup_restore_outlined,
                          size: 16,
                          color: cs.error,
                        ),
                        label: Text(
                          actionLabel!,
                          style: TextStyle(
                            color: cs.error,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        style:
                            OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              side: BorderSide(
                                color: cs.error.withValues(alpha: 0.5),
                              ),
                              backgroundColor: cs.error.withValues(alpha: 0.05),
                            ).copyWith(
                              mouseCursor: const WidgetStatePropertyAll(
                                SystemMouseCursors.click,
                              ),
                            ),
                      )
                    else
                      IconButton(
                        onPressed: onAction,
                        mouseCursor: SystemMouseCursors.click,
                        icon: Icon(
                          actionIcon ?? Icons.settings_backup_restore_outlined,
                          size: 18,
                          color: cs.error,
                        ),
                        tooltip: actionTooltip ?? 'Reset $title',
                        hoverColor: cs.error.withValues(alpha: 0.1),
                        constraints: const BoxConstraints(),
                        padding: const EdgeInsets.all(6),
                      ),
                    if (onEdit != null) const SizedBox(width: 4),
                  ],
                  // Convenience onEdit button
                  if (onEdit != null)
                    IconButton(
                      onPressed: onEdit,
                      mouseCursor: SystemMouseCursors.click,
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 18,
                        color: cs.primary,
                      ),
                      tooltip: 'Edit $title',
                      hoverColor: cs.primary.withValues(alpha: 0.1),
                      constraints: const BoxConstraints(),
                      padding: const EdgeInsets.all(6),
                    ),
                ],
              ],
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: cs.outline.withValues(alpha: 0.8), height: 1),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }
}
