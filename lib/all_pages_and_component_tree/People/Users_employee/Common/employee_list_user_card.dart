import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import '../../../../Global/widgets/file_viewer.dart';
import '../../../../database/database.dart';
import 'package:avdok/services/hierarchy.dart';

class EmployeeListUserCard extends StatefulWidget {
  final AppUser user;
  final ColorScheme colorScheme;
  final TextTheme textTheme;
  final bool isLoading;
  final List<AppUser> allUsers;
  final List<DesignationData> designations;
  final bool isSelected;
  final bool showAssignedTo;
  final bool hasPendingLeave;
  final int pendingCount;

  const EmployeeListUserCard({
    super.key,
    required this.user,
    required this.colorScheme,
    required this.textTheme,
    required this.isLoading,
    required this.allUsers,
    required this.designations,
    this.isSelected = false,
    this.showAssignedTo = true,
    this.hasPendingLeave = false,
    this.pendingCount = 0,
  });

  @override
  State<EmployeeListUserCard> createState() => _EmployeeListUserCardState();
}

class _EmployeeListUserCardState extends State<EmployeeListUserCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _pulseAnimation = Tween<double>(begin: 0.6, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant EmployeeListUserCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPulse();
  }

  /// The pulse drives only the pending-leave dot, which shows when there is
  /// no count badge. Running it on every card regardless kept the app
  /// rendering 60 frames a second whenever an employee list was mounted.
  void _syncPulse() {
    final showsDot = widget.pendingCount <= 0 && widget.hasPendingLeave;
    if (showsDot) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else if (_pulseController.isAnimating) {
      _pulseController.stop();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isLight = theme.brightness == Brightness.light;
    final isCompact = AppBreakpoints.isCompact(context);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isCompact
            ? widget.colorScheme.outline.withValues(alpha: 0.4)
            : (isLight
                  ? const Color.fromARGB(255, 230, 229, 229)
                  : const Color.fromARGB(255, 19, 19, 19)),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: widget.isSelected
              ? widget.colorScheme.tertiary
              : widget.colorScheme.outline.withValues(alpha: 0.8),
          width: widget.isSelected ? 2 : 1,
        ),
      ),
      child: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: widget.colorScheme.primary.withValues(
                  alpha: 0.1,
                ),
                backgroundImage:
                    widget.user.userImage != null &&
                        widget.user.userImage!.isNotEmpty
                    ? storageImageProvider(widget.user.userImage!)
                    : null,
                child:
                    widget.user.userImage == null ||
                        widget.user.userImage!.isEmpty
                    ? Icon(
                        CupertinoIcons.person_fill,
                        color: widget.colorScheme.primary,
                        size: 28,
                      )
                    : null,
              ),
              if (widget.pendingCount > 0)
                Positioned(
                  top: -4,
                  right: -4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1.5,
                    ),
                    constraints: const BoxConstraints(
                      minWidth: 18,
                      minHeight: 18,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.orange,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: isLight
                            ? const Color.fromARGB(255, 230, 229, 229)
                            : const Color.fromARGB(255, 19, 19, 19),
                        width: 2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.orange.withValues(alpha: 0.4),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Text(
                        '${widget.pendingCount}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
                )
              else if (widget.hasPendingLeave)
                Positioned(
                  top: -2,
                  right: -2,
                  child: AnimatedBuilder(
                    animation: _pulseAnimation,
                    builder: (context, _) => Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.orange,
                        border: Border.all(
                          color: isLight
                              ? const Color.fromARGB(255, 230, 229, 229)
                              : const Color.fromARGB(255, 19, 19, 19),
                          width: 2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.orange.withValues(
                              alpha: 0.7 * _pulseAnimation.value,
                            ),
                            blurRadius: 8 * _pulseAnimation.value,
                            spreadRadius: 2 * _pulseAnimation.value,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.user.name ?? 'No Name',
                        style: widget.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (widget.pendingCount > 0) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.orange.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: Colors.orange.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.pending_actions_outlined,
                              size: 13,
                              color: Colors.orange,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${widget.pendingCount} pending',
                              style: widget.textTheme.bodySmall?.copyWith(
                                color: Colors.orange,
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                if (widget.user.email != null && widget.user.email!.isNotEmpty)
                  Text(
                    widget.user.email!,
                    style: widget.textTheme.bodyMedium?.copyWith(
                      color: widget.colorScheme.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.user.employeeId?.isNotEmpty == true)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.orange.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: Colors.orange.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.badge_outlined,
                              size: 14,
                              color: Colors.orange,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              widget.user.employeeId!,
                              style: widget.textTheme.bodySmall?.copyWith(
                                color: Colors.orange,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (widget.user.isUser == true)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.teal.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: Colors.teal.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.person_outline_rounded,
                              size: 14,
                              color: Colors.teal,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'User',
                              style: widget.textTheme.bodySmall?.copyWith(
                                color: Colors.teal,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    // Designation
                    (() {
                      final dsg = widget.designations
                          .where((d) => d.id == widget.user.designationId)
                          .firstOrNull;
                      if (dsg == null || dsg.designationName == null) {
                        return const SizedBox.shrink();
                      }
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.purple.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: Colors.purple.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.work_outline,
                              size: 14,
                              color: Colors.purple,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              dsg.designationName!,
                              style: widget.textTheme.bodySmall?.copyWith(
                                color: Colors.purple,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      );
                    })(),
                    // Assigned To
                    if (widget.showAssignedTo)
                      (() {
                        final assignedNames = [
                          for (final id in widget.user.managerIdList)
                            ?widget.allUsers
                                .where((u) => u.id == id)
                                .firstOrNull
                                ?.name,
                        ];
                        if (assignedNames.isEmpty) {
                          return const SizedBox.shrink();
                        }
                        final assignedName = assignedNames.join(', ');

                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.blue.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.blue.withValues(alpha: 0.2),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.assignment_ind_outlined,
                                size: 14,
                                color: Colors.blue.shade700,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Assigned to: $assignedName',
                                style: widget.textTheme.bodySmall?.copyWith(
                                  color: Colors.blue.shade700,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        );
                      })(),
                  ],
                ),
              ],
            ),
          ),
          if (widget.isLoading)
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
        ],
      ),
    );
  }
}
