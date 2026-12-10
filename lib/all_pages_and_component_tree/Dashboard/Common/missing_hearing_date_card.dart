import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

/// Full-width red alert shown on the dashboard when open cases have no
/// upcoming hearing date. [onView] opens Cases on the No Next Date filter.
/// With [showButton] false (phone) the "View cases" button is hidden and the
/// whole card is tappable instead, doing the same thing.
class MissingHearingDateCard extends StatelessWidget {
  final int count;
  final VoidCallback onView;
  final bool showButton;

  const MissingHearingDateCard({
    super.key,
    required this.count,
    required this.onView,
    this.showButton = true,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    const red = Color(0xFFDC2626);
    final noun = count == 1 ? 'case has' : 'cases have';

    final card = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: red.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: red.withValues(alpha: 0.5)),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        runSpacing: 12,
        spacing: 16,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: red.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  CupertinoIcons.exclamationmark_triangle_fill,
                  color: red,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$count $noun no next hearing date',
                        style: textTheme.titleMedium?.copyWith(
                          color: red,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'The next hearing date is not assigned yet. '
                        'This needs your attention.',
                        style: textTheme.bodyMedium?.copyWith(
                          color: red.withValues(alpha: 0.85),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (showButton)
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: red,
                foregroundColor: Colors.white,
              ),
              onPressed: onView,
              child: const Text('View cases'),
            ),
        ],
      ),
    );

    if (showButton) return card;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onView,
      child: card,
    );
  }
}
