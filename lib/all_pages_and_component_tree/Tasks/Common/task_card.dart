import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import 'assigned_employee_card.dart';

// ─── Main TaskCard ───────────────────────────────────────────
class TaskCard extends StatelessWidget {
  final String title;
  final String? description;
  final String priority;
  final DateTime? dueDate;
  final String assignee; // task creator name
  final String caseId;
  final String? applicantName;
  final String? respondentName;
  final String? courtProceeding;
  final String initials; // creator initials (kept for backward compatibility)
  final String status;
  final bool isCompleted;
  final List<AssignedEmployeeEntry> assignedEmployees;
  final VoidCallback? onTap;
  final bool isSelected;
  final bool isRedo;
  final String? creatorId;
  final String? currentUserId;

  const TaskCard({
    super.key,
    required this.title,
    this.description,
    required this.priority,
    required this.dueDate,
    required this.assignee,
    required this.caseId,
    this.applicantName,
    this.respondentName,
    this.courtProceeding,
    required this.initials,
    required this.status,
    this.isCompleted = false,
    this.assignedEmployees = const [],
    this.onTap,
    this.isSelected = false,
    this.isRedo = false,
    this.creatorId,
    this.currentUserId,
  });

  // ── Priority configuration ──────────────────────────────────
  ({Color fg, Color bg, IconData icon}) _priorityConfig() {
    switch (priority.toLowerCase()) {
      case 'routine':
        return (
          fg: Colors.blue.shade700,
          bg: Colors.blue.withValues(alpha: 0.1),
          icon: Icons.schedule_outlined,
        );
      case 'standard':
        return (
          fg: Colors.teal.shade700,
          bg: Colors.teal.withValues(alpha: 0.1),
          icon: Icons.work_outline,
        );
      case 'urgent':
        return (
          fg: Colors.orange.shade700,
          bg: Colors.orange.withValues(alpha: 0.1),
          icon: Icons.priority_high_outlined,
        );
      case 'critical':
        return (
          fg: Colors.red.shade700,
          bg: Colors.red.withValues(alpha: 0.1),
          icon: Icons.error_outline,
        );
      default:
        return (
          fg: Colors.blue.shade700,
          bg: Colors.blue.withValues(alpha: 0.1),
          icon: Icons.schedule_outlined,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    final pc = _priorityConfig();

    final int total = assignedEmployees.length;
    final int submitted = assignedEmployees
        .where((e) => e.status == AssignedTaskStatus.submitted)
        .length;

    final bool isOverallCompleted = total > 0 && submitted == total;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: cs.outline.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected
                  ? cs.tertiary
                  : cs.outline.withValues(alpha: 0.1),
              width: isSelected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Top section ───────────────────────────────────────
              Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  currentUserId != creatorId ? 16 : 0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Priority badge + due date
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final isNarrow = constraints.maxWidth < 400;
                        if (isNarrow) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: pc.bg,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: pc.fg.withValues(alpha: 0.2),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(pc.icon, size: 14, color: pc.fg),
                                        const SizedBox(width: 4),
                                        Text(
                                          priority.toUpperCase(),
                                          style: tt.labelSmall?.copyWith(
                                            color: pc.fg,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.6,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (currentUserId == creatorId)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: isOverallCompleted ? Colors.green.withValues(alpha: 0.1) : Colors.orange.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: isOverallCompleted ? Colors.green.withValues(alpha: 0.2) : Colors.orange.withValues(alpha: 0.2),
                                        ),
                                      ),
                                      child: Text(
                                        isOverallCompleted ? 'COMPLETED' : 'PENDING',
                                        style: tt.labelSmall?.copyWith(
                                          color: isOverallCompleted ? Colors.green.shade700 : Colors.orange.shade700,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ),
                                  if (currentUserId != creatorId)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: isCompleted ? Colors.green.withValues(alpha: 0.1) : Colors.orange.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: isCompleted ? Colors.green.withValues(alpha: 0.2) : Colors.orange.withValues(alpha: 0.2),
                                        ),
                                      ),
                                      child: Text(
                                        status.toUpperCase(),
                                        style: tt.labelSmall?.copyWith(
                                          color: isCompleted ? Colors.green.shade700 : Colors.orange.shade700,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ),
                                  if (isRedo && currentUserId != creatorId)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: Colors.red.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: Colors.red.withValues(alpha: 0.2)),
                                      ),
                                      child: Text(
                                        'REDO',
                                        style: tt.labelSmall?.copyWith(
                                          color: Colors.red.shade700,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              if (currentUserId != creatorId) ...[
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Icon(Icons.schedule_rounded, size: 13, color: cs.onSurface.withValues(alpha: 0.45)),
                                    const SizedBox(width: 4),
                                    Text(
                                      dueDate != null ? DateFormat('dd MMM yyyy, hh:mm a').format(dueDate!.toLocal()) : 'No due date',
                                      style: tt.labelSmall?.copyWith(color: cs.onSurface.withValues(alpha: 0.55), fontWeight: FontWeight.w500),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          );
                        }
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: pc.bg,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: pc.fg.withValues(alpha: 0.2)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(pc.icon, size: 14, color: pc.fg),
                                      const SizedBox(width: 4),
                                      Text(
                                        priority.toUpperCase(),
                                        style: tt.labelSmall?.copyWith(color: pc.fg, fontWeight: FontWeight.w800, letterSpacing: 0.6),
                                      ),
                                    ],
                                  ),
                                ),
                                if (currentUserId == creatorId)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: isOverallCompleted ? Colors.green.withValues(alpha: 0.1) : Colors.orange.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: isOverallCompleted ? Colors.green.withValues(alpha: 0.2) : Colors.orange.withValues(alpha: 0.2)),
                                    ),
                                    child: Text(
                                      isOverallCompleted ? 'COMPLETED' : 'PENDING',
                                      style: tt.labelSmall?.copyWith(
                                        color: isOverallCompleted ? Colors.green.shade700 : Colors.orange.shade700,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                  ),
                                if (currentUserId != creatorId)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: isCompleted ? Colors.green.withValues(alpha: 0.1) : Colors.orange.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: isCompleted ? Colors.green.withValues(alpha: 0.2) : Colors.orange.withValues(alpha: 0.2)),
                                    ),
                                    child: Text(
                                      status.toUpperCase(),
                                      style: tt.labelSmall?.copyWith(
                                        color: isCompleted ? Colors.green.shade700 : Colors.orange.shade700,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                  ),
                                if (isRedo && currentUserId != creatorId)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: Colors.red.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: Colors.red.withValues(alpha: 0.2)),
                                    ),
                                    child: Text('REDO', style: tt.labelSmall?.copyWith(color: Colors.red.shade700, fontWeight: FontWeight.w800, letterSpacing: 0.6)),
                                  ),
                              ],
                            ),
                            if (currentUserId != creatorId)
                              Row(
                                children: [
                                  Icon(Icons.schedule_rounded, size: 13, color: cs.onSurface.withValues(alpha: 0.45)),
                                  const SizedBox(width: 4),
                                  Text(
                                    dueDate != null ? DateFormat('dd MMM yyyy, hh:mm a').format(dueDate!.toLocal()) : 'No due date',
                                    style: tt.labelSmall?.copyWith(color: cs.onSurface.withValues(alpha: 0.55), fontWeight: FontWeight.w500),
                                  ),
                                ],
                              ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 12),

                    // Title
                    Text(
                      title,
                      style: tt.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: cs.onSurface,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Creator + Case
                    if (currentUserId != creatorId) ...[
                      Row(
                        children: [
                          _metaChip(
                            context,
                            icon: Icons.person_outline_rounded,
                            label: 'Created by: $assignee',
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    // Case card — only show if caseId has a real value
                    if (caseId.trim().isNotEmpty && caseId != 'N/A' && caseId != 'null') ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest.withValues(
                            alpha: 0.5,
                          ),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: cs.outline.withValues(alpha: 0.1),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.blue.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                caseId,
                                style: tt.labelSmall?.copyWith(
                                  color: Colors.blue.shade700,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Flexible(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          applicantName ?? 'N/A',
                                          style: tt.labelLarge?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: cs.onSurface,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (courtProceeding == 'Applicant') ...[
                                        const SizedBox(width: 4),
                                        Icon(
                                          Icons.star_rounded,
                                          size: 14,
                                          color: Colors.amber.shade700,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  child: Text(
                                    'vs',
                                    style: tt.labelSmall?.copyWith(
                                      color: cs.onSurface.withValues(alpha: 0.5),
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                ),
                                Flexible(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          respondentName ?? 'N/A',
                                          style: tt.labelLarge?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: cs.onSurface,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (courtProceeding == 'Respondent') ...[
                                        const SizedBox(width: 4),
                                        Icon(
                                          Icons.star_rounded,
                                          size: 14,
                                          color: Colors.amber.shade700,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              if (currentUserId == creatorId) ...[
                const SizedBox(height: 14),
                Divider(
                  height: 1,
                  color: cs.outline.withValues(alpha: 0.8),
                  indent: 16,
                  endIndent: 16,
                ),

                // ── Assigned Employees Section ────────────────────────
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Section header
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Assigned To',
                            style: tt.labelMedium?.copyWith(
                              color: cs.onSurface.withValues(alpha: 0.55),
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.3,
                            ),
                          ),
                          Text(
                            '$submitted / $total Submitted',
                            style: tt.labelSmall?.copyWith(
                              color: total > 0 && submitted == total
                                  ? const Color(0xFF1B5E20)
                                  : cs.onSurface.withValues(alpha: 0.5),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      // ── Employee cards ────────────────────────────
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          ...assignedEmployees.map(
                            (emp) => AssignedEmployeeCard(entry: emp),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metaChip(
    BuildContext context, {
    required IconData icon,
    required String label,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: cs.onSurface.withValues(alpha: 0.5)),
        const SizedBox(width: 4),
        Text(
          label,
          style: tt.bodySmall?.copyWith(
            color: cs.onSurface.withValues(alpha: 0.65),
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
