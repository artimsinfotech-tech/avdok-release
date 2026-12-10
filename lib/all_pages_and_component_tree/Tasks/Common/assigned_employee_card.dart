import 'package:material_ui/material_ui.dart';
import '../../../Global/widgets/file_viewer.dart';

enum AssignedTaskStatus { pending, inProgress, submitted, redo }

class AssignedEmployeeEntry {
  final String id;
  final String employeeId;
  final String? userId;
  final String name;
  final String? imageUrl;
  final String? expectedSubmissionDate;
  final String? submissionDate;
  final String? submissionMessage;
  final String? logs;
  final AssignedTaskStatus status;
  final bool redo;
  final String? redoReason;
  final bool pending;

  const AssignedEmployeeEntry({
    this.id = '',
    this.employeeId = '',
    this.userId,
    required this.name,
    this.imageUrl,
    this.expectedSubmissionDate,
    this.submissionDate,
    this.submissionMessage,
    this.logs,
    required this.status,
    this.redo = false,
    this.redoReason,
    this.pending = true,
  });
}

class AssignedEmployeeCard extends StatelessWidget {
  final AssignedEmployeeEntry entry;
  final bool isCreator;

  const AssignedEmployeeCard({
    super.key,
    required this.entry,
    this.isCreator = false,
  });

  ({Color fg, Color bg, IconData icon}) _statusMeta(AssignedTaskStatus s) {
    switch (s) {
      case AssignedTaskStatus.submitted:
        return (
          fg: const Color(0xFF1B5E20),
          bg: const Color(0xFFE8F5E9),
          icon: Icons.check_circle_rounded,
        );
      case AssignedTaskStatus.inProgress:
        return (
          fg: const Color(0xFF0D47A1),
          bg: const Color(0xFFE3F2FD),
          icon: Icons.timelapse_rounded,
        );
      case AssignedTaskStatus.redo:
        return (
          fg: const Color(0xFFB71C1C),
          bg: const Color(0xFFFFEBEE),
          icon: Icons.replay_rounded,
        );
      case AssignedTaskStatus.pending:
        return (
          fg: const Color(0xFF4E342E),
          bg: const Color(0xFFFBE9E7),
          icon: Icons.hourglass_top_rounded,
        );
    }
  }

  String _statusLabel(AssignedTaskStatus s) {
    switch (s) {
      case AssignedTaskStatus.submitted:
        return 'Submitted';
      case AssignedTaskStatus.inProgress:
        return 'In Progress';
      case AssignedTaskStatus.redo:
        return 'Redo';
      case AssignedTaskStatus.pending:
        return 'Pending';
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final meta = _statusMeta(entry.status);
    final label = _statusLabel(entry.status);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outline.withValues(alpha: 0.1)),
        boxShadow: [
          BoxShadow(
            color: cs.shadow.withValues(alpha: 0.03),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildAvatar(cs, tt, radius: 14),
          const SizedBox(width: 8),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.name,
                style: tt.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                  fontSize: 12,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (entry.submissionDate != null && entry.submissionDate!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.event_available_rounded,
                      size: 10,
                      color: cs.onSurface.withValues(alpha: 0.5),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      entry.submissionDate!,
                      style: tt.labelSmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.6),
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
              ] else ...[
                const SizedBox(height: 4),
              ],
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  if (isCreator)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: cs.primaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'Creator',
                        style: tt.labelSmall?.copyWith(
                          color: cs.onPrimaryContainer,
                          fontWeight: FontWeight.bold,
                          fontSize: 8,
                        ),
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: meta.bg,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(meta.icon, size: 10, color: meta.fg),
                        const SizedBox(width: 4),
                        Text(
                          label,
                          style: tt.labelSmall?.copyWith(
                            color: meta.fg,
                            fontWeight: FontWeight.w800,
                            fontSize: 9,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAvatar(ColorScheme cs, TextTheme tt, {required double radius}) {
    if (entry.imageUrl != null && entry.imageUrl!.isNotEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundImage: storageImageProvider(entry.imageUrl!),
        backgroundColor: cs.secondaryContainer,
      );
    }

    final initials = entry.name.trim().isNotEmpty
        ? entry.name.trim().split(' ').take(2).map((w) => w[0]).join()
        : '?';

    final hue = (entry.name.codeUnits.fold(0, (a, b) => a + b) % 12) * 30.0;
    final avatarColor = HSLColor.fromAHSL(1, hue, 0.55, 0.45).toColor();

    return CircleAvatar(
      radius: radius,
      backgroundColor: avatarColor.withValues(alpha: 0.18),
      child: Text(
        initials.toUpperCase(),
        style: tt.labelSmall?.copyWith(
          color: avatarColor,
          fontWeight: FontWeight.bold,
          fontSize: radius * 0.8,
        ),
      ),
    );
  }
}
