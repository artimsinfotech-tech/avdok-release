import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../Function/profit_loss_data.dart' show PnlView;

// ─────────────────────────────────────────────────────────────────────────────
// Shared building blocks of the financial reports (Profit & Loss, Cash Flow):
// the view toggle, period chips, headline card, bar chart and small helpers.
// ─────────────────────────────────────────────────────────────────────────────

const Color kReportGreen = Color(0xFF16A34A);
const Color kReportRed = Color(0xFFEF4444);
const List<Color> kReportPositiveGradient = [
  Color(0xFF16A34A),
  Color(0xFF0D9488),
];
const List<Color> kReportNegativeGradient = [
  Color(0xFFDC2626),
  Color(0xFFEA580C),
];

// ── View toggle (Full Year / Quarterly / Monthly) ───────────────────────────

class ReportViewToggle extends StatelessWidget {
  final PnlView selected;
  final ValueChanged<PnlView> onChanged;

  const ReportViewToggle({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    const items = [
      (PnlView.year, 'Full Year', Icons.calendar_view_month_rounded),
      (PnlView.quarter, 'Quarterly', Icons.view_week_rounded),
      (PnlView.month, 'Monthly', Icons.calendar_month_rounded),
    ];

    return Container(
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in items)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => onChanged(item.$1),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected == item.$1
                        ? cs.primary
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        item.$3,
                        size: 15,
                        color: selected == item.$1
                            ? cs.onPrimary
                            : cs.onSurface.withValues(alpha: 0.6),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        item.$2,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: selected == item.$1
                              ? cs.onPrimary
                              : cs.onSurface.withValues(alpha: 0.7),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// "View" caption + toggle, matching the label style of the dropdowns.
class ReportViewPicker extends StatelessWidget {
  final PnlView selected;
  final ValueChanged<PnlView> onChanged;

  const ReportViewPicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'View',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.bold,
            color: cs.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 6),
        ReportViewToggle(selected: selected, onChanged: onChanged),
      ],
    );
  }
}

// ── Period chips ("Whole year · Q1 · Q2 …") ─────────────────────────────────

class ReportPeriodChips extends StatelessWidget {
  final List<String> labels;
  final int? focus;
  final ValueChanged<int?> onSelected;

  const ReportPeriodChips({
    super.key,
    required this.labels,
    required this.focus,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    Widget chip(String label, bool selected, VoidCallback onTap) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: selected ? cs.primary.withValues(alpha: 0.12) : cs.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: selected
                    ? cs.primary
                    : cs.outline.withValues(alpha: 0.6),
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected
                    ? cs.primary
                    : cs.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ),
        ),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'Look at',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: cs.onSurface.withValues(alpha: 0.6),
            fontWeight: FontWeight.w600,
          ),
        ),
        chip('Whole year', focus == null, () => onSelected(null)),
        for (var i = 0; i < labels.length; i++)
          chip(labels[i], focus == i, () => onSelected(i)),
      ],
    );
  }
}

// ── Headline card ───────────────────────────────────────────────────────────

class ReportHeroStat {
  final String label;
  final String value;
  final IconData icon;

  const ReportHeroStat(this.label, this.value, this.icon);
}

/// The one number everybody wants, on a green (good) or red (bad) gradient,
/// with a plain-language sentence and a "used vs. kept" bar.
class ReportHeroCard extends StatelessWidget {
  final bool isPositive;
  final String title;
  final String scope;
  final String amount;
  final String? badge;
  final String sentence;

  /// Share (0–1) of the bar that was "used up"; null hides the bar.
  final double? usedShare;
  final String barLeft;
  final String? barRight;
  final List<ReportHeroStat> stats;

  const ReportHeroCard({
    super.key,
    required this.isPositive,
    required this.title,
    required this.scope,
    required this.amount,
    required this.sentence,
    required this.stats,
    this.badge,
    this.usedShare,
    this.barLeft = '',
    this.barRight,
  });

  @override
  Widget build(BuildContext context) {
    final gradient = isPositive
        ? kReportPositiveGradient
        : kReportNegativeGradient;
    final usedFlex = ((usedShare ?? 0).clamp(0.0, 1.0) * 1000).round();
    final restFlex = 1000 - usedFlex;

    Widget stat(ReportHeroStat s) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(s.icon, size: 18, color: Colors.white),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  s.label,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  s.value,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: gradient,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: gradient.first.withValues(alpha: 0.25),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isPositive
                      ? Icons.trending_up_rounded
                      : Icons.trending_down_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    scope,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 14,
            runSpacing: 8,
            children: [
              Text(
                amount,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 42,
                  height: 1.05,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1,
                ),
              ),
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    badge!,
                    style: TextStyle(
                      color: gradient.first,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            sentence,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
          if (usedShare != null) ...[
            const SizedBox(height: 18),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                height: 12,
                child: Row(
                  children: [
                    if (usedFlex > 0)
                      Expanded(
                        flex: usedFlex,
                        child: Container(
                          color: Colors.white.withValues(alpha: 0.35),
                        ),
                      ),
                    if (restFlex > 0 && isPositive)
                      Expanded(
                        flex: restFlex,
                        child: Container(color: Colors.white),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    barLeft,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
                if (barRight != null)
                  Text(
                    barRight!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
          ],
          if (stats.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [for (final s in stats) stat(s)],
            ),
          ],
        ],
      ),
    );
  }
}

// ── Small helpers ───────────────────────────────────────────────────────────

class ReportPill extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;

  const ReportPill({
    super.key,
    required this.icon,
    required this.text,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class ReportLegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const ReportLegendDot({super.key, required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
  }
}

/// A tile with an icon, a label, a value and a one-line explanation.
class ReportInfoTile extends StatelessWidget {
  final String label;
  final String value;
  final String hint;
  final IconData icon;
  final Color color;

  const ReportInfoTile({
    super.key,
    required this.label,
    required this.value,
    required this.hint,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: tt.bodySmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.6),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text(
                  hint,
                  style: tt.labelSmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.5),
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A responsive grid of [ReportInfoTile]s.
class ReportInfoTileGrid extends StatelessWidget {
  final List<ReportInfoTile> tiles;

  const ReportInfoTileGrid({super.key, required this.tiles});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final cols = c.maxWidth >= 900 ? 3 : (c.maxWidth >= 560 ? 2 : 1);
        final w = (c.maxWidth - (cols - 1) * 12) / cols;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [for (final t in tiles) SizedBox(width: w, child: t)],
        );
      },
    );
  }
}

/// "How this report is calculated" box.
class ReportNotesCard extends StatelessWidget {
  final String title;
  final List<String> notes;

  const ReportNotesCard({
    super.key,
    this.title = 'How this report is calculated',
    required this.notes,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.primary.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Text(
                title,
                style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final n in notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6, right: 8),
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        color: cs.onSurface.withValues(alpha: 0.5),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      n,
                      style: tt.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.65),
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ── Two-bar chart ───────────────────────────────────────────────────────────

/// One pair of bars (e.g. money in / money out) for a period.
class ReportBarGroup {
  final String label;
  final double a;
  final double b;

  /// Small text above the bars (e.g. the net result) and its colour.
  final String? topText;
  final Color? topColor;
  final String tooltip;

  const ReportBarGroup({
    required this.label,
    required this.a,
    required this.b,
    required this.tooltip,
    this.topText,
    this.topColor,
  });
}

class ReportBarChart extends StatelessWidget {
  final List<ReportBarGroup> groups;
  final int? focus;
  final ValueChanged<int>? onTap;
  final Color aColor;
  final Color bColor;

  const ReportBarChart({
    super.key,
    required this.groups,
    required this.focus,
    required this.onTap,
    this.aColor = kReportGreen,
    this.bColor = kReportRed,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    var maxV = 1.0;
    for (final g in groups) {
      maxV = math.max(maxV, math.max(g.a, g.b));
    }

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 650),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) {
        return SizedBox(
          height: 230,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < groups.length; i++)
                Expanded(child: _group(cs, i, groups[i], maxV, t)),
            ],
          ),
        );
      },
    );
  }

  Widget _group(
    ColorScheme cs,
    int i,
    ReportBarGroup g,
    double maxV,
    double t,
  ) {
    final dimmed = focus != null && focus != i;

    return Tooltip(
      message: g.tooltip,
      child: MouseRegion(
        cursor: onTap == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap == null ? null : () => onTap!(i),
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 150),
            opacity: dimmed ? 0.4 : 1,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: focus == i
                    ? cs.primary.withValues(alpha: 0.07)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: [
                  SizedBox(
                    height: 22,
                    child: g.topText == null
                        ? const SizedBox.shrink()
                        : FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              g.topText!,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: g.topColor,
                              ),
                            ),
                          ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, c) {
                        final barW = math.min(20.0, c.maxWidth / 3.4);
                        double h(double v) => (v / maxV) * c.maxHeight * t;
                        Widget bar(double v, Color color) => Container(
                          width: barW,
                          height: math.max(v > 0 ? 3.0 : 0.0, h(v)),
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(5),
                            ),
                          ),
                        );
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            bar(g.a, aColor),
                            SizedBox(width: math.min(4, barW / 4)),
                            bar(g.b, bColor),
                          ],
                        );
                      },
                    ),
                  ),
                  Container(
                    height: 1.5,
                    color: cs.outline.withValues(alpha: 0.5),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    g.label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: focus == i
                          ? FontWeight.w800
                          : FontWeight.w600,
                      color: cs.onSurface.withValues(alpha: 0.75),
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A coloured bar row: icon + label + amount + percentage of the total.
class ReportShareRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String amountText;
  final double share; // 0–1
  final Color color;

  const ReportShareRow({
    super.key,
    required this.icon,
    required this.label,
    required this.amountText,
    required this.share,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final s = share.isNaN ? 0.0 : share.clamp(0.0, 1.0);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                amountText,
                style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              SizedBox(
                width: 52,
                child: Text(
                  '${(s * 100).toStringAsFixed(0)}%',
                  textAlign: TextAlign.right,
                  style: tt.bodySmall?.copyWith(
                    color: cs.onSurface.withValues(alpha: 0.55),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: s,
              minHeight: 7,
              backgroundColor: color.withValues(alpha: 0.12),
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ],
      ),
    );
  }
}
