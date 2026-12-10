import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import '../../../database/database.dart';
import '../Common/task_details.dart';
import '../Common/assigned_employee_card.dart';

class TaskDetailsBottomSheet extends StatelessWidget {
  const TaskDetailsBottomSheet({
    super.key,
    required this.task,
    required this.taskTypeName,
    required this.status,
    required this.userStatus,
    required this.dueDateText,
    required this.createdBy,
    required this.assignees,
    this.caseItem,
    this.applicantName,
    this.respondentName,
    required this.currentUserId,
    this.creatorUserId,
    required this.isOverallCompleted,
    required this.isUserCompleted,
    required this.isRedo,
    this.onUpdated,
  });

  final AppTask task;
  final String taskTypeName;
  final String status;
  final String userStatus;
  final String dueDateText;
  final String? createdBy;
  final List<AssignedEmployeeEntry> assignees;
  final Case? caseItem;
  final String? applicantName;
  final String? respondentName;
  final String currentUserId;
  final String? creatorUserId;
  final bool isOverallCompleted;
  final bool isUserCompleted;
  final bool isRedo;
  final VoidCallback? onUpdated;

  static void show(
    BuildContext context, {
    required AppTask task,
    required String taskTypeName,
    required String status,
    required String userStatus,
    required String dueDateText,
    required String createdBy,
    required List<AssignedEmployeeEntry> assignees,
    Case? caseItem,
    String? applicantName,
    String? respondentName,
    required String currentUserId,
    String? creatorUserId,
    required bool isOverallCompleted,
    required bool isUserCompleted,
    required bool isRedo,
    VoidCallback? onUpdated,
  }) {
    final content = Builder(
      builder: (context) {
        final bottomInset = MediaQuery.of(context).viewInsets.bottom;
        return Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: TaskDetailsBottomSheet(
            task: task,
            taskTypeName: taskTypeName,
            status: status,
            userStatus: userStatus,
            dueDateText: dueDateText,
            createdBy: createdBy,
            assignees: assignees,
            caseItem: caseItem,
            applicantName: applicantName,
            respondentName: respondentName,
            currentUserId: currentUserId,
            creatorUserId: creatorUserId,
            isOverallCompleted: isOverallCompleted,
            isUserCompleted: isUserCompleted,
            isRedo: isRedo,
            onUpdated: () {
              Navigator.of(context).pop();
              onUpdated?.call();
            },
          ),
        );
      },
    );

    if (AppBreakpoints.isCompact(context)) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        isDismissible: false,
        // Keep the modal's drag enabled so the inner
        // DraggableScrollableSheet can be resized by dragging.
        enableDrag: true,
        backgroundColor: Colors.transparent,
        builder: (context) => content,
      );
    } else {
      showGeneralDialog(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Task Details',
        barrierColor: Colors.black.withValues(alpha: 0.5),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (context, animation, secondaryAnimation) => Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: content,
            ),
          ),
        ),
        transitionBuilder: (context, animation, secondaryAnimation, child) {
          return SlideTransition(
            position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
                .animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeInOutCubic,
                  ),
                ),
            child: child,
          );
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isCompact = AppBreakpoints.isCompact(context);

    return DraggableScrollableSheet(
      initialChildSize: isCompact ? 0.9 : 1.0,
      minChildSize: isCompact ? 0.5 : 1.0,
      maxChildSize: 1.0,
      // Size to the fractional extent instead of filling the modal, so
      // drag gestures resize this sheet rather than fighting the parent.
      expand: !isCompact,
      snap: isCompact,
      builder: (context, scrollController) {
        return SafeArea(
          child: Container(
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: isCompact
                  ? const BorderRadius.vertical(top: Radius.circular(20))
                  : const BorderRadius.horizontal(left: Radius.circular(12)),
            ),
            // No GestureDetector wrapper here: an opaque tap detector
            // around the scroll view competes for the drag gesture.
            // Keyboard dismisses on scroll drag instead.
            child: SingleChildScrollView(
              controller: scrollController,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                children: [
                  // Keep the handle inside the scrollable so dragging
                  // it drives the sheet.
                  if (isCompact)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colorScheme.outline.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  TaskDetailsPanel(
                    task: task,
                    taskTypeName: taskTypeName,
                    status: status,
                    userStatus: userStatus,
                    dueDateText: dueDateText,
                    createdBy: createdBy,
                    assignees: assignees,
                    caseItem: caseItem,
                    applicantName: applicantName,
                    respondentName: respondentName,
                    currentUserId: currentUserId,
                    creatorUserId: creatorUserId,
                    isOverallCompleted: isOverallCompleted,
                    isUserCompleted: isUserCompleted,
                    isUserRedo: isRedo,
                    onUpdated: onUpdated,
                    isModal: true,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
