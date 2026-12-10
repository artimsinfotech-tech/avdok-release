import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:avdok/Global/functions/ist_time.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/plan_access.dart';

/// Shown where a paid plan shows "Active / Expires on …" for a firm that has
/// never paid: "Free trial · 5 days left", or "Free trial ended". Renders
/// nothing for a paid firm or one that hasn't picked its trial plan yet.
///
/// [compact] gives the short status chip; otherwise the end date and time are
/// spelled out.
class TrialStatusPill extends StatelessWidget {
  final bool compact;

  const TrialStatusPill({super.key, this.compact = true});

  @override
  Widget build(BuildContext context) {
    final firm = Globals.firmDetails;
    if (firm == null || !PlanAccess.isTrialFirm(firm)) {
      return const SizedBox.shrink();
    }
    final state = PlanAccess.stateOf(firm);
    if (state == PlanState.needsTrialPlan) return const SizedBox.shrink();

    final ended = state == PlanState.trialEnded;
    final left = PlanAccess.remaining(firm) ?? Duration.zero;
    final color = ended
        ? Colors.red.shade600
        : (left < const Duration(days: 1)
              ? Colors.deepOrange
              : const Color(0xFF5C6BC0));

    final String label;
    if (ended) {
      label = 'Free trial ended';
    } else if (compact) {
      label = 'Free trial · ${PlanAccess.formatRemaining(left)} left';
    } else {
      final end = IstTime.toIst(firm.trialEndsAt!);
      label =
          'Free trial ends ${DateFormat('dd MMM yyyy, h:mm a').format(end)}';
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: compact ? color : color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: compact
            ? null
            : Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            ended ? Icons.cancel_rounded : Icons.workspace_premium_rounded,
            size: compact ? 11 : 14,
            color: compact ? Colors.white : color,
          ),
          SizedBox(width: compact ? 3 : 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: compact ? Colors.white : color,
                fontSize: compact ? 10.5 : 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
