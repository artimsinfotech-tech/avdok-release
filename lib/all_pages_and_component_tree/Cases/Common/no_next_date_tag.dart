import 'package:material_ui/material_ui.dart';

/// Red tag for open cases with no upcoming hearing date.
class NoNextDateTag extends StatelessWidget {
  const NoNextDateTag({super.key});

  @override
  Widget build(BuildContext context) {
    const red = Color(0xFFDC2626);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: red.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: red.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.event_busy_rounded, size: 14, color: red),
          const SizedBox(width: 4),
          Text(
            'No next hearing date',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: red,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
