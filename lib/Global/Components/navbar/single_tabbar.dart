import 'package:material_ui/material_ui.dart';

class SingleTabBar extends StatelessWidget {
  final String title;
  final IconData? icon;
  final bool isSelected;
  final bool isParentSelected; // When collapsed and a child is selected
  final bool isSidebarHovered;
  final bool hasChildren;
  final bool isExpanded;
  final bool isSubTab;
  final int badgeCount;

  /// Additional count badges that render a small directional icon next to
  /// the number (e.g. received vs. created pending tasks). Each badge is
  /// only rendered when its [count] is greater than zero, and the arrow
  /// appears only when an [icon] is provided (both badges shown together).
  final List<({int count, IconData? icon})> iconBadges;
  final VoidCallback onTap;

  const SingleTabBar({
    super.key,
    required this.title,
    this.icon,
    required this.isSelected,
    this.isParentSelected = false,
    required this.isSidebarHovered,
    this.hasChildren = false,
    this.isExpanded = false,
    this.isSubTab = false,
    this.badgeCount = 0,
    this.iconBadges = const [],
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final collapsedWithSelectedChild =
        hasChildren && isParentSelected && !isExpanded;

    final effectivelySelected =
        isSelected ||
        (!isSidebarHovered && isParentSelected) ||
        collapsedWithSelectedChild;

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isSidebarHovered ? 14 : 11,
        vertical: 2,
      ),
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(8),
        hoverColor: isSelected
            ? Colors.transparent
            : colorScheme.primary.withValues(alpha: 0.1),
        child: Container(
          height: 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: effectivelySelected
                ? colorScheme.tertiary.withValues(alpha: 0.1)
                : Colors.transparent,
            // Removed the strong border to match the clean design
          ),
          padding: isSidebarHovered
              ? const EdgeInsets.only(left: 12, right: 12)
              : const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Icon(
                icon ?? Icons.circle_outlined,
                color: effectivelySelected
                    ? colorScheme
                          .tertiary // Bright for active
                    : colorScheme.onSurface.withValues(
                        alpha: isSubTab ? 0.4 : 0.5, // Muted for inactive
                      ),
                size: isSubTab ? 18 : 20,
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: isSidebarHovered ? 12 : 0,
              ),
              Expanded(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: isSidebarHovered ? 1.0 : 0.0,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            color: effectivelySelected
                                ? colorScheme.tertiary
                                : colorScheme.onSurface.withValues(
                                    alpha: hasChildren
                                        ? 0.8
                                        : (isSubTab ? 0.5 : 0.6),
                                  ),
                            fontWeight: effectivelySelected
                                ? FontWeight.w600
                                : (hasChildren
                                      ? FontWeight.w700
                                      : FontWeight.w500),
                            fontSize: isSubTab ? 13 : 14,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (badgeCount > 0) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.orange,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '$badgeCount',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              height: 1,
                            ),
                          ),
                        ),
                      ],
                      for (final badge in iconBadges) ...[
                        if (badge.count > 0) ...[
                          const SizedBox(width: 6),
                          _IconBadge(count: badge.count, icon: badge.icon),
                        ],
                      ],
                      if (hasChildren) ...[
                        const SizedBox(width: 4),
                        AnimatedRotation(
                          turns: isExpanded ? 0.5 : 0.0,
                          duration: const Duration(milliseconds: 200),
                          child: Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 18,
                            color: colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A single orange count pill, optionally prefixed with a small directional
/// icon. The icon is only rendered when provided (both received and created
/// badges appearing together); a lone badge shows just the number.
class _IconBadge extends StatelessWidget {
  final int count;
  final IconData? icon;

  const _IconBadge({required this.count, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.orange,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 10, color: Colors.white),
            const SizedBox(width: 2),
          ],
          Text(
            '$count',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              height: 1,
            ),
          ),
        ],
      ),
    );
  }
}
