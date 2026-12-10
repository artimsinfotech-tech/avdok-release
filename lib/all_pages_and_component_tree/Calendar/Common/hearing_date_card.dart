import 'dart:async';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:uuid/uuid.dart';
import 'dart:convert';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../services/approval_service.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import 'add_or_edit_hearing_date.dart';
import 'package:intl/intl.dart';

class HearingDateCard extends StatefulWidget {
  final String hearingDateId;
  final String caseNumber;
  final String? court;
  final String? highCourt;
  final String? bench;
  final String? tribunal;
  final String? subBench;
  final String? applicantName;
  final String? respondentName;
  final String? courtProceeding;
  final String? caseType;
  final String? courtComplex;
  final String? courtNumber;
  final String? advocateName;
  final String? assignedAdvocateName;
  final DateTime hearingDate;
  final String? hearingMode;
  final VoidCallback? onDeleted;
  final String? caseId;
  final String? applicantAdvocateId;
  final String? respondentAdvocateId;
  final bool showActions;
  final bool showDate;

  const HearingDateCard({
    super.key,
    required this.hearingDateId,
    required this.caseNumber,
    this.court,
    this.highCourt,
    this.bench,
    this.tribunal,
    this.subBench,
    this.applicantName,
    this.respondentName,
    this.courtProceeding,
    this.caseType,
    this.courtComplex,
    this.courtNumber,
    this.advocateName,
    this.assignedAdvocateName,
    required this.hearingDate,
    this.hearingMode,
    this.onDeleted,
    this.caseId,
    this.applicantAdvocateId,
    this.respondentAdvocateId,
    this.showActions = true,
    this.showDate = false,
  });

  @override
  State<HearingDateCard> createState() => _HearingDateCardState();
}

class _HearingDateCardState extends State<HearingDateCard> {
  bool _isPendingApproval = false;
  List<String> _pendingApprovalIds = [];
  StreamSubscription<List<String>>? _approvalSubscription;
  late Stream<Permission> _permissionStream;
  bool _isAssignedProxyOnly = false;

  @override
  void initState() {
    super.initState();
    _permissionStream = watchUserPermission('calender_hearing_date');
    _checkApprovalStatus();
    _checkAssignedProxyStatus();
  }

  @override
  void didUpdateWidget(covariant HearingDateCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hearingDateId != widget.hearingDateId) {
      // Re-evaluate pending status immediately for the new ID
      setState(() {
        _isPendingApproval = _pendingApprovalIds.contains(widget.hearingDateId);
      });
      // Re-check assigned proxy status for the new hearing date
      _checkAssignedProxyStatus();
    }
  }

  @override
  void dispose() {
    _approvalSubscription?.cancel();
    super.dispose();
  }

  void _checkApprovalStatus() {
    _approvalSubscription =
        ApprovalService.watchPendingApprovalIds('hearing_date').listen((
          pendingIds,
        ) {
          _pendingApprovalIds = pendingIds;
          if (mounted) {
            setState(() {
              _isPendingApproval = pendingIds.contains(widget.hearingDateId);
            });
          }
        });
  }

  void _checkAssignedProxyStatus() {
    final user = Globals.userDetails;
    final currentUserId = user?.id;

    if (currentUserId == null) {
      if (mounted) {
        setState(() {
          _isAssignedProxyOnly = false;
        });
      }
      return;
    }

    // Check if user is admin
    final bool isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    if (isAdmin) {
      if (mounted) {
        setState(() {
          _isAssignedProxyOnly = false;
        });
      }
      return;
    }

    // Quick synchronous check: if user is the case advocate, they're not a proxy
    final isApplicantAdvocate = widget.applicantAdvocateId == currentUserId;
    final isRespondentAdvocate = widget.respondentAdvocateId == currentUserId;
    final isCaseAdvocate = isApplicantAdvocate || isRespondentAdvocate;

    // If user is the case advocate, immediately set to false
    if (isCaseAdvocate) {
      if (mounted) {
        setState(() {
          _isAssignedProxyOnly = false;
        });
      }
      return;
    }

    // User is not the case advocate - check permission for canViewAll
    userPermission('cases').then((permission) {
      final bool canViewAll = permission.hasCanViewAll;

      if (mounted) {
        setState(() {
          // If canViewAll is true, not a proxy. Otherwise, is a proxy.
          _isAssignedProxyOnly = !canViewAll;
        });
      }
    });
  }

  Future<void> _handleEdit() async {
    if (!Globals.checkInternetWithToast()) return;

    if (_isPendingApproval) {
      ToastService.show(
        'Editing is restricted for this hearing date due to a pending approval request.',
        type: ToastType.error,
      );
      return;
    }

    if (_isAssignedProxyOnly) {
      ToastService.show(
        'You are only assigned as a proxy for this hearing date. You cannot edit this hearing date.',
        type: ToastType.error,
      );
      return;
    }

    final user = Globals.userDetails;
    final bool isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    // Admins can edit without permission check
    if (!isAdmin) {
      final permission = await userPermission('calender_hearing_date');
      if (!permission.hasCanUpdate && !permission.hasCanCreate) {
        ToastService.show(
          'You do not have permission to edit hearing dates',
          type: ToastType.error,
        );
        return;
      }
    }

    final db = AppDatabase.instance;
    final hearingDate = await (db.select(
      db.hearingDates,
    )..where((t) => t.id.equals(widget.hearingDateId))).getSingleOrNull();

    if (hearingDate == null) {
      ToastService.show('Hearing date not found', type: ToastType.error);
      return;
    }

    if (!mounted) return;

    if (AppBreakpoints.isCompact(context)) {
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (context) =>
            AddOrEditHearingDate(hearingDate: hearingDate, edit: true),
      );
    } else {
      await showGeneralDialog(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Edit Hearing Date',
        barrierColor: Colors.black.withValues(alpha: 0.5),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (context, animation, secondaryAnimation) {
          return Align(
            alignment: Alignment.centerRight,
            child: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: 500,
                height: double.infinity,
                child: AddOrEditHearingDate(
                  hearingDate: hearingDate,
                  edit: true,
                ),
              ),
            ),
          );
        },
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

  Future<void> _handleDelete() async {
    if (!Globals.checkInternetWithToast()) return;

    if (_isPendingApproval) {
      ToastService.show(
        'Deletion is restricted for this hearing date due to a pending approval request.',
        type: ToastType.error,
      );
      return;
    }

    if (_isAssignedProxyOnly) {
      ToastService.show(
        'You are only assigned as a proxy for this hearing date. You cannot delete this hearing date.',
        type: ToastType.error,
      );
      return;
    }

    final user = Globals.userDetails;
    final bool isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    // Admins can delete without permission check
    if (!isAdmin) {
      final permission = await userPermission('calender_hearing_date');
      if (!permission.hasCanDelete) {
        ToastService.show(
          'You do not have permission to delete hearing dates',
          type: ToastType.error,
        );
        return;
      }
    }

    if (!mounted) return;

    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Hearing Date?',
      message:
          'Are you sure you want to delete this hearing date? This action cannot be undone.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );

    if (confirmed != true || !mounted) return;

    try {
      final db = AppDatabase.instance;
      final hearingDate = await (db.select(
        db.hearingDates,
      )..where((t) => t.id.equals(widget.hearingDateId))).getSingleOrNull();

      if (hearingDate == null) {
        ToastService.show('Hearing date not found', type: ToastType.error);
        return;
      }

      // Check if delete needs approval
      final permission = await userPermission('calender_hearing_date');
      final bool deleteNeedsApproval = permission.hasDeleteNeedsApproval;

      if (isAdmin || !deleteNeedsApproval) {
        // Direct delete for admin or when approval not needed
        await db
            .into(db.hearingDates)
            .insert(
              hearingDate.copyWith(rowDeleted: true),
              mode: InsertMode.insertOrReplace,
            );

        // Sync to cloud
        await LocalToCloud.syncData(
          ops: [
            SyncOp(
              tableName: 'hearing_date',
              type: SyncType.delete,
              description: 'Deleted hearing date for case ${widget.caseNumber}',
              data: {'id': widget.hearingDateId},
            ),
          ],
          popOnSuccess: false,
        );

        ToastService.show(
          'Hearing date deleted successfully',
          type: ToastType.success,
        );

        widget.onDeleted?.call();
      } else {
        // Send for approval - insert locally too so UI updates immediately
        final approvalId = const Uuid().v4();
        final firmId = Globals.firmDetails?.id ?? '';

        final approvalOp = SyncOp(
          tableName: 'global_approval',
          type: SyncType.insert,
          description:
              'Sent hearing date delete request for approval: Case ${widget.caseNumber}',
          data: {
            'id': approvalId,
            'description':
                'Hearing Date Delete Request: Case ${widget.caseNumber}',
            'approval_type': 'Delete',
            'status': 'Pending',
            'action_by': user!.id,
            'firm_id': firmId,
            'table_name': 'hearing_date',
            'update_or_delete_row_id': widget.hearingDateId,
            'old_data': jsonEncode({
              'id': widget.hearingDateId,
              'case_number': widget.caseNumber,
              'applicant_name': widget.applicantName,
              'respondent_name': widget.respondentName,
              'court_proceeding': widget.courtProceeding,
              'case_type': widget.caseType,
              'court_complex': widget.courtComplex,
              'court_number': widget.courtNumber,
              'advocate_name': widget.advocateName,
              'assigned_advocate_name': widget.assignedAdvocateName,
              'hearing_date': widget.hearingDate.toIso8601String(),
              'hearing_mode': widget.hearingMode,
              'firm_id': firmId,
            }),
          },
        );

        final recipientIds = await getApprovalRecipients(
          'calender_hearing_date',
        );

        if (mounted) {
          if (recipientIds.isNotEmpty) {
            final notificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description:
                  'Created approval notification for hearing date delete',
              data: {
                'id': const Uuid().v4(),
                'title': 'Hearing Date Delete Request',
                'text':
                    'A request to delete hearing date for case "${widget.caseNumber}" has been submitted by ${user.name ?? 'Employee'}.',
                'route_page': 'global_approval_phone',
                'send_to': jsonEncode(recipientIds),
              },
            );
            await LocalToCloud.syncData(
              context: context,
              ops: [approvalOp, notificationOp],
              popOnSuccess: false,
            );
          } else {
            await LocalToCloud.syncData(
              context: context,
              ops: [approvalOp],
              popOnSuccess: false,
            );
          }

          ToastService.show(
            'Delete request sent for approval',
            type: ToastType.success,
          );
          widget.onDeleted?.call();
        }
      }
    } catch (e) {
      ToastService.show(
        'Failed to delete hearing date: $e',
        type: ToastType.error,
      );
    }
  }

  bool get _hasAssignedAdvocate =>
      widget.assignedAdvocateName != null &&
      widget.assignedAdvocateName!.isNotEmpty &&
      widget.assignedAdvocateName != 'N/A' &&
      widget.assignedAdvocateName != 'Unknown' &&
      widget.assignedAdvocateName != 'null';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colorScheme.outline.withValues(alpha: 1),
          width: 1,
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Case Number and Action Buttons
          LayoutBuilder(
            builder: (context, constraints) {
              final isPhone = constraints.maxWidth < 600;
              return Row(
                crossAxisAlignment: isPhone
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  if (isPhone)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.blue.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            widget.caseNumber,
                            style: textTheme.labelSmall?.copyWith(
                              color: Colors.blue.shade700,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (widget.hearingMode != null) ...[
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  widget.hearingMode!.toLowerCase() == 'virtual'
                                  ? Colors.purple.withValues(alpha: 0.15)
                                  : widget.hearingMode!.toLowerCase() ==
                                        'onsite'
                                  ? Colors.green.withValues(alpha: 0.15)
                                  : Colors.grey.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color:
                                    widget.hearingMode!.toLowerCase() ==
                                        'virtual'
                                    ? Colors.purple.withValues(alpha: 0.5)
                                    : widget.hearingMode!.toLowerCase() ==
                                          'onsite'
                                    ? Colors.green.withValues(alpha: 0.5)
                                    : Colors.grey.withValues(alpha: 0.5),
                                width: 1,
                              ),
                            ),
                            child: Text(
                              widget.hearingMode!,
                              style: textTheme.labelSmall?.copyWith(
                                color:
                                    widget.hearingMode!.toLowerCase() ==
                                        'virtual'
                                    ? Colors.purple.shade700
                                    : widget.hearingMode!.toLowerCase() ==
                                          'onsite'
                                    ? Colors.green.shade700
                                    : Colors.grey.shade700,
                                fontWeight: FontWeight.w600,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ],
                      ],
                    )
                  else
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.blue.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            widget.caseNumber,
                            style: textTheme.labelSmall?.copyWith(
                              color: Colors.blue.shade700,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (widget.hearingMode != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  widget.hearingMode!.toLowerCase() == 'virtual'
                                  ? Colors.purple.withValues(alpha: 0.15)
                                  : widget.hearingMode!.toLowerCase() ==
                                        'onsite'
                                  ? Colors.green.withValues(alpha: 0.15)
                                  : Colors.grey.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color:
                                    widget.hearingMode!.toLowerCase() ==
                                        'virtual'
                                    ? Colors.purple.withValues(alpha: 0.5)
                                    : widget.hearingMode!.toLowerCase() ==
                                          'onsite'
                                    ? Colors.green.withValues(alpha: 0.5)
                                    : Colors.grey.withValues(alpha: 0.5),
                                width: 1,
                              ),
                            ),
                            child: Text(
                              widget.hearingMode!,
                              style: textTheme.labelSmall?.copyWith(
                                color:
                                    widget.hearingMode!.toLowerCase() ==
                                        'virtual'
                                    ? Colors.purple.shade700
                                    : widget.hearingMode!.toLowerCase() ==
                                          'onsite'
                                    ? Colors.green.shade700
                                    : Colors.grey.shade700,
                                fontWeight: FontWeight.w600,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  if (widget.showDate) ...[
                    if (!isPhone) const SizedBox(width: 12),
                    if (isPhone) const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.secondaryContainer.withValues(
                          alpha: 0.15,
                        ),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: colorScheme.secondary.withValues(alpha: 0.8),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.calendar_today_outlined,
                            size: 12,
                            color: colorScheme.secondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            DateFormat(
                              'dd MMM yyyy',
                            ).format(widget.hearingDate),
                            style: textTheme.labelSmall?.copyWith(
                              color: colorScheme.secondary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const Spacer(),
                  // Edit and Delete Buttons
                  if (widget.showActions)
                    StreamBuilder<Permission>(
                      stream: _permissionStream,
                      builder: (context, snapshot) {
                        final permission = snapshot.data;

                        // Debug: Check what permission we're getting
                        if (snapshot.hasError) {
                          debugPrint(
                            'Permission stream error: ${snapshot.error}',
                          );
                        }

                        final user = Globals.userDetails;
                        final bool isAdmin =
                            user?.admin == true ||
                            user?.adminAdvocate == true ||
                            user?.designationId == null;

                        // Admins should always see buttons
                        if (isAdmin) {
                          return LayoutBuilder(
                            builder: (context, constraints) {
                              final isPhone = constraints.maxWidth < 600;
                              return Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                      color:
                                          (_isPendingApproval ||
                                              _isAssignedProxyOnly)
                                          ? colorScheme.outline
                                          : colorScheme.primary,
                                    ),
                                    onPressed:
                                        (_isPendingApproval ||
                                            _isAssignedProxyOnly)
                                        ? () => ToastService.show(
                                            _isAssignedProxyOnly
                                                ? 'You are only assigned as a proxy for this hearing date. You cannot edit this hearing date.'
                                                : 'Editing is restricted for this hearing date due to a pending approval request.',
                                            type: ToastType.error,
                                          )
                                        : () => _handleEdit(),
                                    tooltip: _isPendingApproval
                                        ? 'Pending Approval'
                                        : _isAssignedProxyOnly
                                        ? 'Assigned Proxy Only'
                                        : 'Edit Hearing Date',
                                    padding: EdgeInsets.zero,
                                    constraints: BoxConstraints(
                                      minWidth: isPhone ? 20 : 28,
                                      minHeight: isPhone ? 20 : 28,
                                    ),
                                  ),
                                  const SizedBox(width: 0),
                                  IconButton(
                                    icon: Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                      color:
                                          (_isPendingApproval ||
                                              _isAssignedProxyOnly)
                                          ? colorScheme.outline
                                          : colorScheme.error,
                                    ),
                                    onPressed:
                                        (_isPendingApproval ||
                                            _isAssignedProxyOnly)
                                        ? () => ToastService.show(
                                            _isAssignedProxyOnly
                                                ? 'You are only assigned as a proxy for this hearing date. You cannot delete this hearing date.'
                                                : 'Deletion is restricted for this hearing date due to a pending approval request.',
                                            type: ToastType.error,
                                          )
                                        : () => _handleDelete(),
                                    tooltip: _isPendingApproval
                                        ? 'Pending Approval'
                                        : _isAssignedProxyOnly
                                        ? 'Assigned Proxy Only'
                                        : 'Delete Hearing Date',
                                    padding: EdgeInsets.zero,
                                    constraints: BoxConstraints(
                                      minWidth: isPhone ? 20 : 28,
                                      minHeight: isPhone ? 20 : 28,
                                    ),
                                  ),
                                ],
                              );
                            },
                          );
                        }

                        if (permission == null) return const SizedBox.shrink();

                        final hasEditPermission =
                            permission.hasCanUpdate || permission.hasCanCreate;
                        final hasDeletePermission = permission.hasCanDelete;

                        // Debug: Print permission status
                        debugPrint(
                          'Calendar Hearing Date Permissions - Edit: $hasEditPermission, Delete: $hasDeletePermission, '
                          'canUpdate: ${permission.hasCanUpdate}, canCreate: ${permission.hasCanCreate}, '
                          'canDelete: ${permission.hasCanDelete}',
                        );

                        if (!hasEditPermission && !hasDeletePermission) {
                          return const SizedBox.shrink();
                        }

                        return LayoutBuilder(
                          builder: (context, constraints) {
                            final isPhone = constraints.maxWidth < 600;
                            return Row(
                              mainAxisSize: MainAxisSize.min,

                              children: [
                                if (hasEditPermission) ...[
                                  IconButton(
                                    icon: Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                      color:
                                          (_isPendingApproval ||
                                              _isAssignedProxyOnly)
                                          ? colorScheme.outline
                                          : colorScheme.primary,
                                    ),
                                    onPressed:
                                        (_isPendingApproval ||
                                            _isAssignedProxyOnly)
                                        ? () => ToastService.show(
                                            _isAssignedProxyOnly
                                                ? 'You are only assigned as a proxy for this hearing date. You cannot edit this hearing date.'
                                                : 'Editing is restricted for this hearing date due to a pending approval request.',
                                            type: ToastType.error,
                                          )
                                        : () => _handleEdit(),
                                    tooltip: _isPendingApproval
                                        ? 'Pending Approval'
                                        : _isAssignedProxyOnly
                                        ? 'Assigned Proxy Only'
                                        : 'Edit Hearing Date',
                                    padding: EdgeInsets.zero,
                                    constraints: BoxConstraints(
                                      minWidth: isPhone ? 20 : 28,
                                      minHeight: isPhone ? 20 : 28,
                                    ),
                                  ),
                                  const SizedBox(width: 0),
                                ],
                                if (hasDeletePermission) ...[
                                  IconButton(
                                    icon: Icon(
                                      Icons.delete_outline,
                                      size: 18,
                                      color:
                                          (_isPendingApproval ||
                                              _isAssignedProxyOnly)
                                          ? colorScheme.outline
                                          : colorScheme.error,
                                    ),
                                    onPressed:
                                        (_isPendingApproval ||
                                            _isAssignedProxyOnly)
                                        ? () => ToastService.show(
                                            _isAssignedProxyOnly
                                                ? 'You are only assigned as a proxy for this hearing date. You cannot delete this hearing date.'
                                                : 'Deletion is restricted for this hearing date due to a pending approval request.',
                                            type: ToastType.error,
                                          )
                                        : () => _handleDelete(),
                                    tooltip: _isPendingApproval
                                        ? 'Pending Approval'
                                        : _isAssignedProxyOnly
                                        ? 'Assigned Proxy Only'
                                        : 'Delete Hearing Date',
                                    padding: EdgeInsets.zero,
                                    constraints: BoxConstraints(
                                      minWidth: isPhone ? 20 : 28,
                                      minHeight: isPhone ? 20 : 28,
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        );
                      },
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),

          // Applicant vs Respondent
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            runAlignment: WrapAlignment.start,
            alignment: WrapAlignment.start,
            spacing: 6,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      widget.applicantName ?? 'N/A',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.courtProceeding == 'Applicant') ...[
                    const SizedBox(width: 4),
                    Icon(
                      Icons.star_rounded,
                      size: 16,
                      color: Colors.amber.shade700,
                    ),
                  ],
                ],
              ),
              Text(
                'vs',
                style: textTheme.labelMedium?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.5),
                  fontWeight: FontWeight.w500,
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      widget.respondentName ?? 'N/A',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.courtProceeding == 'Respondent') ...[
                    const SizedBox(width: 4),
                    Icon(
                      Icons.star_rounded,
                      size: 16,
                      color: Colors.amber.shade700,
                    ),
                  ],
                ],
              ),
            ],
          ),

          // Court & Jurisdiction rows (each rendered only when present)
          if (widget.court != null && widget.court!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.account_balance_rounded,
              label: 'Court',
              value: widget.court!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (widget.highCourt != null && widget.highCourt!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.account_balance_outlined,
              label: 'High Court',
              value: widget.highCourt!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (widget.tribunal != null && widget.tribunal!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.gavel_rounded,
              label: 'Tribunal',
              value: widget.tribunal!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (widget.bench != null && widget.bench!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.account_balance_outlined,
              label: 'Bench',
              value: widget.bench!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (widget.subBench != null && widget.subBench!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.domain_outlined,
              label: 'District Commission',
              value: widget.subBench!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (widget.courtComplex != null &&
              widget.courtComplex!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.business_outlined,
              label: 'Court Complex',
              value:
                  (widget.courtNumber != null &&
                      widget.courtNumber!.trim().isNotEmpty)
                  ? '${widget.courtComplex!.trim()} (${widget.courtNumber!.trim()})'
                  : widget.courtComplex!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            )
          else if (widget.courtNumber != null &&
              widget.courtNumber!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.meeting_room_outlined,
              label: 'Court Number',
              value: widget.courtNumber!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (widget.caseType != null && widget.caseType!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.gavel_outlined,
              label: 'Case Type',
              value: widget.caseType!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.8)),
          const SizedBox(height: 8),

          // Bottom section: Advocate and Assigned Advocate
          LayoutBuilder(
            builder: (context, constraints) {
              final isPhone = constraints.maxWidth < 600;

              return isPhone
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.person_outline,
                              size: 16,
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Advocate : ${widget.advocateName ?? 'Not assigned'}',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.7,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_hasAssignedAdvocate) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Icon(
                                Icons.assignment_ind_outlined,
                                size: 16,
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Assigned : ${widget.assignedAdvocateName}',
                                style: textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.7,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    )
                  : Row(
                      children: [
                        Icon(
                          Icons.person_outline,
                          size: 16,
                          color: colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Advocate: ${widget.advocateName}',
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                        ),
                        if (_hasAssignedAdvocate) ...[
                          const SizedBox(width: 24),
                          Expanded(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Icon(
                                  Icons.assignment_ind_outlined,
                                  size: 16,
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.6,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Assigned: ${widget.assignedAdvocateName}',
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.7,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow({
    required IconData icon,
    required String label,
    required String value,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(
            icon,
            size: 14,
            color: colorScheme.onSurface.withValues(alpha: 0.6),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: RichText(
              text: TextSpan(
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.7),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  TextSpan(
                    text: value,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
