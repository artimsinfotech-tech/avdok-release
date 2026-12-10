import 'package:material_ui/material_ui.dart';

class StatCard extends StatelessWidget {
  final String label;
  final String count;
  final Color? color;
  final double? countFontSize;
  final TextStyle? countStyle;

  const StatCard({
    super.key,
    required this.label,
    required this.count,
    this.color,
    this.countFontSize,
    this.countStyle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final cardColor = color ?? colorScheme.primary;

    final defaultStyle = textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.bold,
      color: cardColor,
      fontSize: countFontSize,
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            count,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: countStyle ?? defaultStyle,
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.7),
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
