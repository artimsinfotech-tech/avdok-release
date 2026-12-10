import 'package:material_ui/material_ui.dart';

import '../../../../services/globals.dart';

/// One GST report in the Reports list (a sub-card of the GST card).
class GstSectionHead {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;

  /// Listed under the "Misc. GST Reports" label.
  final bool misc;

  const GstSectionHead({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.misc = false,
  });
}

/// Id of the GST card itself.
const String kGstGroupId = 'gst';

/// The GST reports, in the order of the GST report list.
const List<GstSectionHead> kGstSections = [
  GstSectionHead(
    id: 'gstr1',
    title: 'GSTR-1',
    subtitle: 'Service invoices · Excel, JSON, PDF',
    icon: Icons.outbox_rounded,
  ),

  GstSectionHead(
    id: 'gstr3b',
    title: 'GSTR-3B',
    subtitle: 'Outward services · CA working paper',
    icon: Icons.summarize_rounded,
  ),

  GstSectionHead(
    id: 'gstr9',
    title: 'GSTR-9 (Annual)',
    subtitle: 'Annual services · CA working paper',
    icon: Icons.event_note_rounded,
  ),
  GstSectionHead(
    id: 'gst_audit',
    title: 'Internal Audit',
    subtitle: 'Service invoice checks before filing',
    icon: Icons.fact_check_rounded,
    misc: true,
  ),
  GstSectionHead(
    id: 'gst_register',
    title: 'GST Tax Register',
    subtitle: 'Service invoice tax register',
    icon: Icons.menu_book_rounded,
    misc: true,
  ),
];

GstSectionHead? gstSectionById(String id) {
  for (final s in kGstSections) {
    if (s.id == id) return s;
  }
  return null;
}

/// The GST reports are only offered to firms that have a GST number.
bool firmHasGst() => Globals.firmDetails?.gstNumber?.trim().isNotEmpty == true;

// ── Tiles ───────────────────────────────────────────────────────────────────

class GstGroupTile extends StatelessWidget {
  final List<GstSectionHead> sections;
  final String selectedId;
  final ValueChanged<String> onSelected;

  const GstGroupTile({
    super.key,
    required this.sections,
    required this.selectedId,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            color: cs.primary.withValues(alpha: 0.06),
            child: Row(
              children: [
                Icon(Icons.receipt_long_rounded, color: cs.primary, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'GST Reports',
                    style: tt.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < sections.length; i++) ...[
                  if (sections[i].misc && (i == 0 || !sections[i - 1].misc))
                    const GstMiscLabel(),
                  GstSubTile(
                    head: sections[i],
                    isSelected: selectedId == sections[i].id,
                    onTap: () => onSelected(sections[i].id),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class GstSubTile extends StatelessWidget {
  final GstSectionHead head;
  final bool isSelected;
  final VoidCallback onTap;

  const GstSubTile({
    super.key,
    required this.head,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: Colors.transparent,
        animationDuration: Duration.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: isSelected ? cs.tertiary : cs.outline.withValues(alpha: 0.5),
            width: isSelected ? 2 : 1,
          ),
        ),
        child: InkWell(
          onTap: onTap,
          mouseCursor: SystemMouseCursors.click,
          hoverColor: Colors.transparent,
          highlightColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                Icon(
                  head.icon,
                  color: isSelected ? cs.primary : cs.onSurfaceVariant,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        head.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                      Text(
                        head.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isSelected)
                  Icon(
                    Icons.chevron_right_rounded,
                    color: cs.primary,
                    size: 18,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Misc. GST Reports" caption between the sub-cards.
class GstMiscLabel extends StatelessWidget {
  const GstMiscLabel({super.key});

  @override
  Widget build(BuildContext context) {
    return const SizedBox.shrink();
  }
}
