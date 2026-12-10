import 'package:material_ui/material_ui.dart';

import 'adaptive_profile_avatar.dart';

/// One employee in a picker list: round photo (or the name's first letter),
/// the name with an optional muted [subtitle] under it, and the designation
/// as a tag on the right.
class EmployeeOptionRow extends StatelessWidget {
  const EmployeeOptionRow({
    super.key,
    required this.name,
    this.imageUrl,
    this.designation,
    this.subtitle,
  });

  final String name;
  final String? imageUrl;
  final String? designation;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tag = designation?.trim() ?? '';
    final sub = subtitle?.trim() ?? '';

    return Row(
      children: [
        EmployeeAvatar(name: name, imageUrl: imageUrl, radius: 16),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (sub.isNotEmpty)
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
            ],
          ),
        ),
        if (tag.isNotEmpty) ...[
          const SizedBox(width: 8),
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: colorScheme.tertiary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: colorScheme.tertiary.withValues(alpha: 0.3),
                ),
              ),
              child: Text(
                tag,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.tertiary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Small round employee photo, falling back to the name's first letter.
class EmployeeAvatar extends StatelessWidget {
  const EmployeeAvatar({
    super.key,
    required this.name,
    this.imageUrl,
    this.radius = 12,
  });

  final String name;
  final String? imageUrl;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return AdaptiveProfileAvatar(
      imageUrl: imageUrl,
      name: name,
      radius: radius,
      borderWidth: 1.5,
      singleInitial: true,
    );
  }
}
