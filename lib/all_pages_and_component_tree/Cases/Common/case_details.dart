import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:avdok/services/supabase_ref_fetch_service.dart';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:uuid/uuid.dart';
import '../../../database/database.dart';
import '../../../database/local_to_cloud.dart';
import '../../../Global/functions/notification_recipients.dart';
import '../../../Global/components/confirmation_dialog.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/widgets/file_viewer.dart';
import '../../../Global/functions/user_permission.dart';
import '../../../services/globals.dart';
import '../../../Global/Components/section_card.dart';
import '../../../services/supabase_storage_service.dart';
import '../../Master/Court_complex/Common/add_or_edit_court_complex.dart';
import '../../Calendar/Common/add_or_edit_hearing_date.dart';
import 'no_next_date_tag.dart';
import 'case_edit_comp.dart';
import 'case_jurisdiction_edit.dart';

class CaseDetailsWidget extends StatelessWidget {
  final Case caseItem;
  final ThemeData theme;
  final ColorScheme colorScheme;
  final Map<String, String?> names;
  final bool isOngoing;
  final Map<String, dynamic>? hearingDateInfo;
  final bool canUpdateCase;
  final bool isAdmin;
  final List<String> pendingCaseIds;
  final String? selectedCaseId;
  final List<Case> cases;
  final List<HearingDate> hearingDates;
  final VoidCallback setState;
  final Widget Function(IconData icon, String label, String? value)
  buildDetailRow;
  final Widget Function(IconData icon, String label, String? filePath)
  buildFileDetailRow;
  final Widget Function(BuildContext, ThemeData, ColorScheme, String)
  buildHearingTimeline;
  final Widget Function(
    BuildContext, {
    required String title,
    required IconData icon,
    required Color iconColor,
    required bool isApplicant,
    required bool showStar,
    required Case caseItem,
    required ThemeData theme,
    required ColorScheme colorScheme,
  })
  buildProceedingsNestedCard;
  final Function(String caseId, String sectionName)? handleEditClick;

  const CaseDetailsWidget({
    super.key,
    required this.caseItem,
    required this.theme,
    required this.colorScheme,
    required this.names,
    required this.isOngoing,
    required this.hearingDateInfo,
    required this.canUpdateCase,
    required this.isAdmin,
    required this.pendingCaseIds,
    required this.selectedCaseId,
    required this.cases,
    required this.hearingDates,
    required this.setState,
    required this.buildDetailRow,
    required this.buildFileDetailRow,
    required this.buildHearingTimeline,
    required this.buildProceedingsNestedCard,
    this.handleEditClick,
  });

  Future<void> handleDeleteCase(BuildContext context) async {
    if (!Globals.checkInternetWithToast()) return;

    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Case',
      message:
          'WARNING: Deleting this case will permanently remove all associated '
          'information including hearing dates, files, and all related records.\n\n'
          'This action cannot be undone.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.warning_amber_rounded,
      barrierDismissible: false,
      doubleConfirm: true,
      doubleConfirmText: 'Confirm',
      onConfirm: () {},
    );

    if (confirmed != true) return;
    if (!context.mounted) return;
    if (!Globals.checkInternetWithToast()) return;

    final user = Globals.userDetails;
    if (user == null) return;

    final firmId = user.firmId;
    if (firmId == null) {
      ToastService.show('Firm ID not found', type: ToastType.error);
      return;
    }

    final db = AppDatabase.instance;
    final caseId = caseItem.id;
    final caseNumber = caseItem.caseNumber ?? 'N/A';

    // Fetch hearing dates for this case (to soft-delete and include in approval)
    final caseHearingDates =
        await (db.select(db.hearingDates)
              ..where(
                (t) => (t.caseId.equals(caseId)) & (t.rowDeleted.equals(false)),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.date)]))
            .get();

    final hearingsData = caseHearingDates.map((h) {
      return {
        'id': h.id,
        'case_id': h.caseId,
        'firm_id': h.firmId,
        'date': h.date?.toUtc().toIso8601String(),
        'summary': h.summary,
        'hearing_mode': h.hearingMode,
        'assigned_to': h.assignedTo,
        'created_at': h.createdAt.toUtc().toIso8601String(),
        'updated_at': h.updatedAt?.toUtc().toIso8601String(),
        'row_deleted': h.rowDeleted,
      };
    }).toList();

    // Full case data map for approval reference
    final caseDataMap = <String, dynamic>{
      'id': caseItem.id,
      'created_at': caseItem.createdAt.toUtc().toIso8601String(),
      'updated_at': caseItem.updatedAt?.toUtc().toIso8601String(),
      'firm_id': caseItem.firmId,
      'court': caseItem.court,
      'high_court': caseItem.highCourt,
      'bench': caseItem.bench,
      'tribunal': caseItem.tribunal,
      'sub_bench': caseItem.subBench,
      'tribunal_location': caseItem.tribunalLocation,
      'state': caseItem.state,
      'district': caseItem.district,
      'court_complex': caseItem.courtComplex,
      'case_filling_date': caseItem.caseFillingDate?.toUtc().toIso8601String(),
      'case_number': caseItem.caseNumber,
      'case_type': caseItem.caseType,
      'cnr_number': caseItem.cnrNumber,
      'court_proceeding': caseItem.courtProceeding,
      'case_status': caseItem.caseStatus,
      'decision_date': caseItem.decisionDate?.toUtc().toIso8601String(),
      'verdict': caseItem.verdict,
      'final_order_judgement_file': caseItem.finalOrderJudgementFile,
      'diary_no': caseItem.diaryNo,
      'applicant_client_id': caseItem.applicantClientId,
      'respondent_client_id': caseItem.respondentClientId,
      'applicant_name': caseItem.applicantName,
      'respondent_name': caseItem.respondentName,
      'applicant_address': caseItem.applicantAddress,
      'respondent_address': caseItem.respondentAddress,
      'applicant_contact_number': caseItem.applicantContactNumber,
      'respondent_contact_number': caseItem.respondentContactNumber,
      'applicant_advocate_id': caseItem.applicantAdvocateId,
      'applicant_advocate_name': caseItem.applicantAdvocateName,
      'respondent_advocate_id': caseItem.respondentAdvocateId,
      'respondent_advocate_name': caseItem.respondentAdvocateName,
      'applicant_advocate_logs': caseItem.applicantAdvocateLogs,
      'respondent_advocate_logs': caseItem.respondentAdvocateLogs,
      'court_number': caseItem.courtNumber,
      'judge': caseItem.judge,
      'case_filling_type': caseItem.caseFillingType,
      'police_station': caseItem.policeStation,
      'investigation_officer': caseItem.investigationOfficer,
      'under_section': caseItem.underSection,
      'fir_number': caseItem.firNumber,
      'investigation_officer_contact_number':
          caseItem.investigationOfficerContactNumber,
      'row_deleted': caseItem.rowDeleted,
      'hearings': hearingsData,
    };

    if (isAdmin) {
      // ── Admin: Direct soft delete ──────────────────────────────────────────
      // Delete final_order_judgement_file from Supabase Storage
      if (caseItem.finalOrderJudgementFile != null &&
          caseItem.finalOrderJudgementFile!.isNotEmpty) {
        try {
          await SupabaseStorageService.deleteFileByUrl(
            fileUrl: caseItem.finalOrderJudgementFile!,
          );
          debugPrint(
            'CaseDetails: Deleted final_order_judgement_file from storage',
          );
        } catch (e) {
          debugPrint(
            'CaseDetails: Failed to delete final_order_judgement_file: $e',
          );
        }
      }

      if (!context.mounted) return;

      // Build ops: soft-delete case + soft-delete all hearing dates
      final List<SyncOp> ops = [
        SyncOp(
          tableName: 'cases',
          type: SyncType.update,
          data: {'id': caseId, 'row_deleted': true},
          action: 'Delete Case',
          description: 'Deleted case: $caseNumber',
        ),
      ];

      for (final hearing in caseHearingDates) {
        ops.add(
          SyncOp(
            tableName: 'hearing_date',
            type: SyncType.update,
            data: {'id': hearing.id, 'row_deleted': true},
            action: 'Delete Hearing Date',
            description:
                'Deleted hearing date associated with case: $caseNumber',
          ),
        );
      }

      await LocalToCloud.syncData(
        context: context,
        popOnSuccess: false,
        ops: ops,
      );

      ToastService.show('Case deleted successfully');
      setState();
    } else {
      // ── Non-admin: Permission check → Approval flow ────────────────────────
      final permission = await userPermission('cases');
      final bool canDelete = permission.hasCanDelete;
      final bool deleteNeedsApproval = permission.hasDeleteNeedsApproval;

      if (!canDelete) {
        ToastService.show(
          'You do not have permission to delete cases',
          type: ToastType.error,
        );
        return;
      }

      if (!context.mounted) return;

      if (canDelete && deleteNeedsApproval) {
        // Send for approval
        final approvalId = const Uuid().v4();
        final List<SyncOp> ops = [
          SyncOp(
            tableName: 'global_approval',
            type: SyncType.insert,
            description: 'Sent case delete request for approval: $caseNumber',
            data: {
              'id': approvalId,
              'description': 'Case Delete Request: $caseNumber',
              'approval_type': 'Delete',
              'status': 'Pending',
              'action_by': user.id,
              'firm_id': firmId,
              'table_name': 'cases',
              'new_data': jsonEncode(caseDataMap),
              'update_or_delete_row_id': caseId,
            },
          ),
        ];

        final recipientIds = await getApprovalRecipients('cases');
        if (recipientIds.isNotEmpty) {
          ops.add(
            SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Created approval notification for case delete',
              data: {
                'id': const Uuid().v4(),
                'title': 'Case Delete Request',
                'text':
                    'A delete request for case "$caseNumber" has been initiated by ${user.name ?? 'Employee'}.',
                'route_page': 'global_approval_phone',
                'send_to': jsonEncode(recipientIds),
              },
            ),
          );
        }

        if (!context.mounted) return;
        await LocalToCloud.syncData(
          context: context,
          popOnSuccess: false,
          ops: ops,
        );

        ToastService.show('Delete request sent for approval');
        setState();
      } else if (canDelete && !deleteNeedsApproval) {
        // Direct delete (has permission, no approval needed)
        // Delete final_order_judgement_file from Supabase Storage
        if (caseItem.finalOrderJudgementFile != null &&
            caseItem.finalOrderJudgementFile!.isNotEmpty) {
          try {
            await SupabaseStorageService.deleteFileByUrl(
              fileUrl: caseItem.finalOrderJudgementFile!,
            );
            debugPrint(
              'CaseDetails: Deleted final_order_judgement_file from storage',
            );
          } catch (e) {
            debugPrint(
              'CaseDetails: Failed to delete final_order_judgement_file: $e',
            );
          }
        }

        if (!context.mounted) return;

        final List<SyncOp> ops = [
          SyncOp(
            tableName: 'cases',
            type: SyncType.update,
            data: {'id': caseId, 'row_deleted': true},
            action: 'Delete Case',
            description: 'Deleted case: $caseNumber',
          ),
        ];

        for (final hearing in caseHearingDates) {
          ops.add(
            SyncOp(
              tableName: 'hearing_date',
              type: SyncType.update,
              data: {'id': hearing.id, 'row_deleted': true},
              action: 'Delete Hearing Date',
              description:
                  'Deleted hearing date associated with case: $caseNumber',
            ),
          );
        }

        await LocalToCloud.syncData(
          context: context,
          popOnSuccess: false,
          ops: ops,
        );

        ToastService.show('Case deleted successfully');
        setState();
      }
    }
  }

  bool _hasInvestigationDetails(Case c) =>
      c.policeStation != null ||
      c.firNumber != null ||
      c.underSection != null ||
      c.investigationOfficer != null ||
      c.investigationOfficerContactNumber != null;

  /// Court rows for a Consumer Forum case. The forum level is stored as the
  /// consumer tribunal (DCDRC / SCDRC / NCDRC); the state is saved in
  /// `bench` and the district forum in `sub_bench`.
  List<Widget> _consumerForumRows(Case c) {
    final tribunal = c.tribunal ?? '';
    final String? level;
    if (tribunal.startsWith('DCDRC')) {
      level = 'District';
    } else if (tribunal.startsWith('SCDRC')) {
      level = 'State';
    } else if (tribunal.startsWith('NCDRC')) {
      level = 'National';
    } else {
      level = null;
    }
    final bench = c.bench ?? '';
    final subBench = c.subBench ?? '';
    return [
      if (level != null)
        buildDetailRow(Icons.layers_outlined, 'Forum Level', level),
      if (level == 'District' && bench.isNotEmpty)
        buildDetailRow(Icons.location_on_outlined, 'State', bench),
      if (level == 'District' && subBench.isNotEmpty)
        buildDetailRow(Icons.domain_outlined, 'District Forum', subBench),
      if (level == 'State' && bench.isNotEmpty)
        buildDetailRow(Icons.domain_outlined, 'State Forum', bench),
      if (level == 'National' && tribunal.isNotEmpty)
        buildDetailRow(Icons.domain_outlined, 'National Forum', tribunal),
      if (level == null && tribunal.isNotEmpty)
        buildDetailRow(Icons.gavel_rounded, 'Forum', tribunal),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (canUpdateCase || isAdmin) {
      SupabaseRefFetchService.prefetchCaseTypeNames();
    }
    final applicantName = names['applicant'] ?? 'N/A';
    final respondentName = names['respondent'] ?? 'N/A';
    final courtProceeding = caseItem.courtProceeding;
    final caseTypeName = names['caseType'];
    final courtComplexName = names['courtComplex'];
    final districtName = names['district'];
    final hearingDate = hearingDateInfo?['date'] as String?;
    final isNextHearing = hearingDateInfo?['isNext'] as bool? ?? true;
    final showAddHearingButton =
        hearingDateInfo?['showButton'] as bool? ?? false;
    final needsNextDate = hearingDateInfo?['needsNextDate'] as bool? ?? false;

    void addHearingDate() {
      if (!Globals.checkInternetWithToast() || selectedCaseId == null) return;
      if (pendingCaseIds.contains(selectedCaseId)) {
        ToastService.show(
          'This case is pending approval. You cannot add hearing dates yet.',
          type: ToastType.error,
        );
        return;
      }
      if (AppBreakpoints.isCompact(context)) {
        showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          enableDrag: false,
          builder: (ctx) => SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.9,
            child: AddOrEditHearingDate(
              predefinedCaseId: selectedCaseId,
              onCreated: () {
                if (context.mounted) setState();
              },
            ),
          ),
        );
      } else {
        showGeneralDialog(
          context: context,
          barrierDismissible: true,
          barrierLabel: 'Dismiss',
          barrierColor: Colors.black.withValues(alpha: 0.5),
          transitionDuration: const Duration(milliseconds: 300),
          pageBuilder: (ctx, animation, secondaryAnimation) => Align(
            alignment: Alignment.centerRight,
            child: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: 500,
                height: double.infinity,
                child: AddOrEditHearingDate(
                  predefinedCaseId: selectedCaseId,
                  onCreated: () {
                    if (context.mounted) setState();
                  },
                ),
              ),
            ),
          ),
          transitionBuilder: (ctx, animation, secondaryAnimation, child) =>
              SlideTransition(
                position:
                    Tween<Offset>(
                      begin: const Offset(1, 0),
                      end: Offset.zero,
                    ).animate(
                      CurvedAnimation(
                        parent: animation,
                        curve: Curves.easeInOutCubic,
                      ),
                    ),
                child: child,
              ),
        );
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Case Title Header (Applicant vs Respondent)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: colorScheme.outline.withValues(alpha: 0.8),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.blue.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Colors.blue.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Text(
                        caseItem.caseNumber ?? 'N/A',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: Colors.blue.shade700,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color:
                            (caseItem.caseStatus == 'Closed'
                                    ? Colors.green
                                    : Colors.orange)
                                .withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color:
                              (caseItem.caseStatus == 'Closed'
                                      ? Colors.green
                                      : Colors.orange)
                                  .withValues(alpha: 0.3),
                        ),
                      ),
                      child: Text(
                        caseItem.caseStatus ?? 'N/A',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: caseItem.caseStatus == 'Closed'
                              ? Colors.green
                              : Colors.orange,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => handleDeleteCase(context),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: colorScheme.error,
                        size: 20,
                      ),
                      tooltip: 'Delete Case',
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runAlignment: WrapAlignment.start,
                  alignment: WrapAlignment.start,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            applicantName,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onSurface,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (courtProceeding == 'Applicant') ...[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.star_rounded,
                            size: 20,
                            color: Colors.amber.shade700,
                          ),
                        ],
                      ],
                    ),
                    Text(
                      'vs',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            respondentName,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onSurface,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (courtProceeding == 'Respondent') ...[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.star_rounded,
                            size: 20,
                            color: Colors.amber.shade700,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // Next/Last Hearing Date Card (Only for Ongoing Cases)
          if (isOngoing) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 1),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.event_outlined,
                    size: 24,
                    color: colorScheme.tertiary,
                  ),
                  const SizedBox(width: 16),
                  if (hearingDate != null && hearingDate != 'N/A') ...[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isNextHearing
                                ? 'Next Hearing Date'
                                : 'Last Hearing Date',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            hearingDate,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.primary,
                            ),
                          ),
                          if (needsNextDate) ...[
                            const SizedBox(height: 8),
                            const NoNextDateTag(),
                          ],
                        ],
                      ),
                    ),
                  ] else ...[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'No hearing date scheduled',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (needsNextDate) ...[
                            const SizedBox(height: 8),
                            const NoNextDateTag(),
                          ],
                        ],
                      ),
                    ),
                  ],
                  if ((showAddHearingButton && canUpdateCase) || isAdmin)
                    Builder(
                      builder: (context) {
                        if (constraints.maxWidth < AppBreakpoints.compact) {
                          return IconButton(
                            onPressed: addHearingDate,
                            icon: Icon(
                              Icons.add_rounded,
                              size: 20,
                              color: colorScheme.onPrimary,
                            ),
                            style: IconButton.styleFrom(
                              backgroundColor: colorScheme.primary,
                              padding: const EdgeInsets.all(12),
                            ),
                            tooltip: 'Add Hearing Date',
                          );
                        } else {
                          return ElevatedButton.icon(
                            onPressed: addHearingDate,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Add Hearing Date'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: colorScheme.primary,
                              foregroundColor: colorScheme.onPrimary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          );
                        }
                      },
                    ),
                ],
              ),
            ),
            const SizedBox(height: 24),
          ],

          // Case Status & Verdict Card
          SectionCard(
            title: 'Case Status & Verdict',
            icon: Icons.verified_outlined,
            actionWidget: caseItem.caseStatus == 'Closed'
                ? (canUpdateCase || isAdmin)
                      ? Builder(
                          builder: (context) {
                            if (constraints.maxWidth < AppBreakpoints.compact) {
                              return IconButton(
                                onPressed: () {
                                  if (!Globals.checkInternetWithToast()) {
                                    return;
                                  }
                                  if (selectedCaseId != null) {
                                    if (pendingCaseIds.contains(
                                      selectedCaseId,
                                    )) {
                                      ToastService.show(
                                        'This case is pending approval. You cannot update the case status yet.',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                    final selectedCase = cases.firstWhere(
                                      (c) => c.id == selectedCaseId,
                                      orElse: () => Case(
                                        id: '',
                                        createdAt: DateTime.now(),
                                        rowDeleted: false,
                                      ),
                                    );
                                    if (selectedCase.id.isNotEmpty) {
                                      CaseEditDialog.show(
                                        context: context,
                                        caseItem: selectedCase,
                                        colorScheme: Theme.of(
                                          context,
                                        ).colorScheme,
                                        textTheme: Theme.of(context).textTheme,
                                        fields: [
                                          CaseEditFieldConfig(
                                            fieldName: 'case_status',
                                            label: 'Case Status',
                                            type: CaseEditFieldType.dropdown,
                                            hintText: 'Select Status',
                                            dropdownItems: [
                                              DropdownMenuItem(
                                                value: 'Closed',
                                                child: Text('Closed'),
                                              ),
                                              DropdownMenuItem(
                                                value: 'Ongoing',
                                                child: Text('Ongoing'),
                                              ),
                                            ],
                                          ),
                                          CaseEditFieldConfig(
                                            fieldName: 'decision_date',
                                            label: 'Decision Date',
                                            type: CaseEditFieldType.date,
                                            hintText: 'DD/MM/YYYY',
                                            icon: Icons.calendar_month_rounded,
                                            required: true,
                                            isVisible: (values) =>
                                                values['case_status'] ==
                                                'Closed',
                                          ),
                                          CaseEditFieldConfig(
                                            fieldName: 'verdict',
                                            label: 'Verdict',
                                            type: CaseEditFieldType.dropdown,
                                            hintText: 'Select Verdict',
                                            dropdownItems: [
                                              DropdownMenuItem(
                                                value: 'Won',
                                                child: Text('Won'),
                                              ),
                                              DropdownMenuItem(
                                                value: 'Lost',
                                                child: Text('Lost'),
                                              ),
                                              DropdownMenuItem(
                                                value: 'Withdrawn',
                                                child: Text('Withdrawn'),
                                              ),
                                            ],
                                            required: true,
                                            isVisible: (values) =>
                                                values['case_status'] ==
                                                'Closed',
                                          ),
                                          CaseEditFieldConfig(
                                            fieldName:
                                                'final_order_judgement_file',
                                            label: 'Final Order Judgement File',
                                            type: CaseEditFieldType.file,
                                            required: true,
                                            isVisible: (values) =>
                                                values['case_status'] ==
                                                'Closed',
                                          ),
                                        ],
                                        initialValues: {
                                          'case_status':
                                              selectedCase.caseStatus,
                                          'decision_date':
                                              selectedCase.decisionDate,
                                          'verdict': selectedCase.verdict,
                                        },
                                        dialogTitle: 'Edit Closed Case',
                                        headerIcon: Icons.edit_outlined,
                                        onFileView: () {
                                          if (selectedCase
                                                  .finalOrderJudgementFile !=
                                              null) {
                                            openFileViewer(
                                              context,
                                              selectedCase
                                                  .finalOrderJudgementFile!,
                                              title:
                                                  'Final Order Judgement - ${selectedCase.caseNumber ?? 'Case'}',
                                            );
                                          }
                                        },
                                        onSave: () {
                                          setState();
                                        },
                                      );
                                    }
                                  }
                                },
                                icon: Icon(
                                  Icons.edit_outlined,
                                  size: 20,
                                  color: colorScheme.onPrimary,
                                ),
                                style: IconButton.styleFrom(
                                  backgroundColor: colorScheme.primary,
                                  padding: const EdgeInsets.all(12),
                                ),
                                tooltip: 'Update case status',
                              );
                            } else {
                              return ElevatedButton.icon(
                                onPressed: () {
                                  if (!Globals.checkInternetWithToast()) {
                                    return;
                                  }
                                  if (selectedCaseId != null) {
                                    if (pendingCaseIds.contains(
                                      selectedCaseId,
                                    )) {
                                      ToastService.show(
                                        'This case is pending approval. You cannot update the case status yet.',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                    final selectedCase = cases.firstWhere(
                                      (c) => c.id == selectedCaseId,
                                      orElse: () => Case(
                                        id: '',
                                        createdAt: DateTime.now(),
                                        rowDeleted: false,
                                      ),
                                    );
                                    if (selectedCase.id.isNotEmpty) {
                                      CaseEditDialog.show(
                                        context: context,
                                        caseItem: selectedCase,
                                        colorScheme: Theme.of(
                                          context,
                                        ).colorScheme,
                                        textTheme: Theme.of(context).textTheme,
                                        fields: [
                                          CaseEditFieldConfig(
                                            fieldName: 'case_status',
                                            label: 'Case Status',
                                            type: CaseEditFieldType.dropdown,
                                            hintText: 'Select Status',
                                            dropdownItems: [
                                              DropdownMenuItem(
                                                value: 'Closed',
                                                child: Text('Closed'),
                                              ),
                                              DropdownMenuItem(
                                                value: 'Ongoing',
                                                child: Text('Ongoing'),
                                              ),
                                            ],
                                          ),
                                          CaseEditFieldConfig(
                                            fieldName: 'decision_date',
                                            label: 'Decision Date',
                                            type: CaseEditFieldType.date,
                                            hintText: 'DD/MM/YYYY',
                                            icon: Icons.calendar_month_rounded,
                                            required: true,
                                            isVisible: (values) =>
                                                values['case_status'] ==
                                                'Closed',
                                          ),
                                          CaseEditFieldConfig(
                                            fieldName: 'verdict',
                                            label: 'Verdict',
                                            type: CaseEditFieldType.dropdown,
                                            hintText: 'Select Verdict',
                                            dropdownItems: [
                                              DropdownMenuItem(
                                                value: 'Won',
                                                child: Text('Won'),
                                              ),
                                              DropdownMenuItem(
                                                value: 'Lost',
                                                child: Text('Lost'),
                                              ),
                                              DropdownMenuItem(
                                                value: 'Withdrawn',
                                                child: Text('Withdrawn'),
                                              ),
                                            ],
                                            required: true,
                                            isVisible: (values) =>
                                                values['case_status'] ==
                                                'Closed',
                                          ),
                                          CaseEditFieldConfig(
                                            fieldName:
                                                'final_order_judgement_file',
                                            label: 'Final Order Judgement File',
                                            type: CaseEditFieldType.file,
                                            required: true,
                                            isVisible: (values) =>
                                                values['case_status'] ==
                                                'Closed',
                                          ),
                                        ],
                                        initialValues: {
                                          'case_status':
                                              selectedCase.caseStatus,
                                          'decision_date':
                                              selectedCase.decisionDate,
                                          'verdict': selectedCase.verdict,
                                        },
                                        dialogTitle: 'Edit Closed Case',
                                        headerIcon: Icons.edit_outlined,
                                        onFileView: () {
                                          if (selectedCase
                                                  .finalOrderJudgementFile !=
                                              null) {
                                            openFileViewer(
                                              context,
                                              selectedCase
                                                  .finalOrderJudgementFile!,
                                              title:
                                                  'Final Order Judgement - ${selectedCase.caseNumber ?? 'Case'}',
                                            );
                                          }
                                        },
                                        onSave: () {
                                          setState();
                                        },
                                      );
                                    }
                                  }
                                },
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                label: const Text('Update case status'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: colorScheme.primary,
                                  foregroundColor: colorScheme.onPrimary,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                              );
                            }
                          },
                        )
                      : null
                : (caseItem.caseStatus != 'Closed' &&
                      (canUpdateCase || isAdmin))
                ? Builder(
                    builder: (context) {
                      if (constraints.maxWidth < AppBreakpoints.compact) {
                        return IconButton(
                          onPressed: () async {
                            if (!Globals.checkInternetWithToast()) {
                              return;
                            }
                            if (selectedCaseId != null) {
                              if (pendingCaseIds.contains(selectedCaseId)) {
                                ToastService.show(
                                  'This case is pending approval. You cannot mark it as closed yet.',
                                  type: ToastType.error,
                                );
                                return;
                              }
                              // Show confirmation dialog first
                              final confirmed = await ConfirmationDialog.show(
                                context: context,
                                title: 'Mark Case as Closed',
                                message:
                                    'Are you sure you want to mark this case as closed? You will need to provide the decision date, verdict, and final order.',
                                confirmText: 'Continue',
                                cancelText: 'Cancel',
                                icon: Icons.check_circle_outline,
                                isDestructive: false,
                                onConfirm: () {},
                              );

                              // Only proceed if user confirmed
                              if (confirmed == true && context.mounted) {
                                final caseHearingDates = hearingDates
                                    .where(
                                      (h) =>
                                          h.caseId == selectedCaseId &&
                                          h.date != null,
                                    )
                                    .toList();
                                caseHearingDates.sort(
                                  (a, b) => a.date!.compareTo(b.date!),
                                );
                                final lastHearing = caseHearingDates.isNotEmpty
                                    ? caseHearingDates.last
                                    : null;
                                final selectedCase = cases.firstWhere(
                                  (c) => c.id == selectedCaseId,
                                  orElse: () => Case(
                                    id: '',
                                    createdAt: DateTime.now(),
                                    rowDeleted: false,
                                  ),
                                );
                                if (selectedCase.id.isNotEmpty) {
                                  CaseEditDialog.show(
                                    context: context,
                                    caseItem: selectedCase,
                                    colorScheme: Theme.of(context).colorScheme,
                                    textTheme: Theme.of(context).textTheme,
                                    fields: [
                                      CaseEditFieldConfig(
                                        fieldName: 'case_status',
                                        label: 'Case Status',
                                        type: CaseEditFieldType.dropdown,
                                        hintText: 'Select Status',
                                        dropdownItems: [
                                          DropdownMenuItem(
                                            value: 'Closed',
                                            child: Text('Closed'),
                                          ),
                                        ],
                                        readOnly: true,
                                      ),
                                      CaseEditFieldConfig(
                                        fieldName: 'last_hearing_summary',
                                        label: 'Last Hearing Summary',
                                        type: CaseEditFieldType.text,
                                        hintText:
                                            'Enter last hearing summary...',
                                        extraInfo: lastHearing?.date != null
                                            ? '${lastHearing!.date!.day.toString().padLeft(2, '0')}/${lastHearing.date!.month.toString().padLeft(2, '0')}/${lastHearing.date!.year}'
                                            : null,
                                        required: true,
                                      ),
                                      CaseEditFieldConfig(
                                        fieldName: 'decision_date',
                                        label: 'Decision Date',
                                        type: CaseEditFieldType.date,
                                        hintText: 'DD/MM/YYYY',
                                        icon: Icons.calendar_month_rounded,
                                        required: true,
                                        isVisible: (values) =>
                                            values['case_status'] == 'Closed',
                                      ),
                                      CaseEditFieldConfig(
                                        fieldName: 'verdict',
                                        label: 'Verdict',
                                        type: CaseEditFieldType.dropdown,
                                        hintText: 'Select Verdict',
                                        dropdownItems: [
                                          DropdownMenuItem(
                                            value: 'Won',
                                            child: Text('Won'),
                                          ),
                                          DropdownMenuItem(
                                            value: 'Lost',
                                            child: Text('Lost'),
                                          ),
                                          DropdownMenuItem(
                                            value: 'Withdrawn',
                                            child: Text('Withdrawn'),
                                          ),
                                        ],
                                        required: true,
                                        isVisible: (values) =>
                                            values['case_status'] == 'Closed',
                                      ),
                                      CaseEditFieldConfig(
                                        fieldName: 'final_order_judgement_file',
                                        label: 'Final Order Judgement File',
                                        type: CaseEditFieldType.file,
                                        required: true,
                                        isVisible: (values) =>
                                            values['case_status'] == 'Closed',
                                      ),
                                    ],
                                    initialValues: {
                                      'case_status': selectedCase.caseStatus,
                                      'last_hearing_summary':
                                          lastHearing?.summary,
                                      'decision_date':
                                          selectedCase.decisionDate,
                                      'verdict': selectedCase.verdict,
                                    },
                                    presetValues: {'case_status': 'Closed'},
                                    dialogTitle: 'Mark Case as Closed',
                                    headerIcon: Icons.check_circle_outline,
                                    onSave: () {
                                      setState();
                                    },
                                  );
                                }
                              }
                            }
                          },
                          icon: Icon(
                            Icons.check_circle_outline,
                            size: 20,
                            color: colorScheme.onPrimary,
                          ),
                          style: IconButton.styleFrom(
                            backgroundColor: colorScheme.primary,
                            padding: const EdgeInsets.all(12),
                          ),
                          tooltip: 'Mark case as closed',
                        );
                      } else {
                        return ElevatedButton.icon(
                          onPressed: () async {
                            if (!Globals.checkInternetWithToast()) {
                              return;
                            }
                            if (selectedCaseId != null) {
                              if (pendingCaseIds.contains(selectedCaseId)) {
                                ToastService.show(
                                  'This case is pending approval. You cannot mark it as closed yet.',
                                  type: ToastType.error,
                                );
                                return;
                              }
                              // Show confirmation dialog first
                              final confirmed = await ConfirmationDialog.show(
                                context: context,
                                title: 'Mark Case as Closed',
                                message:
                                    'Are you sure you want to mark this case as closed? You will need to provide the decision date, verdict, and final order.',
                                confirmText: 'Continue',
                                cancelText: 'Cancel',
                                icon: Icons.check_circle_outline,
                                isDestructive: false,
                                onConfirm: () {},
                              );

                              // Only proceed if user confirmed
                              if (confirmed == true && context.mounted) {
                                final caseHearingDates = hearingDates
                                    .where(
                                      (h) =>
                                          h.caseId == selectedCaseId &&
                                          h.date != null,
                                    )
                                    .toList();
                                caseHearingDates.sort(
                                  (a, b) => a.date!.compareTo(b.date!),
                                );
                                final lastHearing = caseHearingDates.isNotEmpty
                                    ? caseHearingDates.last
                                    : null;
                                final selectedCase = cases.firstWhere(
                                  (c) => c.id == selectedCaseId,
                                  orElse: () => Case(
                                    id: '',
                                    createdAt: DateTime.now(),
                                    rowDeleted: false,
                                  ),
                                );
                                if (selectedCase.id.isNotEmpty) {
                                  CaseEditDialog.show(
                                    context: context,
                                    caseItem: selectedCase,
                                    colorScheme: Theme.of(context).colorScheme,
                                    textTheme: Theme.of(context).textTheme,
                                    fields: [
                                      CaseEditFieldConfig(
                                        fieldName: 'case_status',
                                        label: 'Case Status',
                                        type: CaseEditFieldType.dropdown,
                                        hintText: 'Select Status',
                                        dropdownItems: [
                                          DropdownMenuItem(
                                            value: 'Closed',
                                            child: Text('Closed'),
                                          ),
                                        ],
                                        readOnly: true,
                                      ),
                                      CaseEditFieldConfig(
                                        fieldName: 'last_hearing_summary',
                                        label: 'Last Hearing Summary',
                                        type: CaseEditFieldType.text,
                                        hintText:
                                            'Enter last hearing summary...',
                                        extraInfo: lastHearing?.date != null
                                            ? '${lastHearing!.date!.day.toString().padLeft(2, '0')}/${lastHearing.date!.month.toString().padLeft(2, '0')}/${lastHearing.date!.year}'
                                            : null,
                                        required: true,
                                      ),
                                      CaseEditFieldConfig(
                                        fieldName: 'decision_date',
                                        label: 'Decision Date',
                                        type: CaseEditFieldType.date,
                                        hintText: 'DD/MM/YYYY',
                                        icon: Icons.calendar_month_rounded,
                                        required: true,
                                        isVisible: (values) =>
                                            values['case_status'] == 'Closed',
                                      ),
                                      CaseEditFieldConfig(
                                        fieldName: 'verdict',
                                        label: 'Verdict',
                                        type: CaseEditFieldType.dropdown,
                                        hintText: 'Select Verdict',
                                        dropdownItems: [
                                          DropdownMenuItem(
                                            value: 'Won',
                                            child: Text('Won'),
                                          ),
                                          DropdownMenuItem(
                                            value: 'Lost',
                                            child: Text('Lost'),
                                          ),
                                          DropdownMenuItem(
                                            value: 'Withdrawn',
                                            child: Text('Withdrawn'),
                                          ),
                                        ],
                                        required: true,
                                        isVisible: (values) =>
                                            values['case_status'] == 'Closed',
                                      ),
                                      CaseEditFieldConfig(
                                        fieldName: 'final_order_judgement_file',
                                        label: 'Final Order Judgement File',
                                        type: CaseEditFieldType.file,
                                        required: true,
                                        isVisible: (values) =>
                                            values['case_status'] == 'Closed',
                                      ),
                                    ],
                                    initialValues: {
                                      'case_status': selectedCase.caseStatus,
                                      'last_hearing_summary':
                                          lastHearing?.summary,
                                      'decision_date':
                                          selectedCase.decisionDate,
                                      'verdict': selectedCase.verdict,
                                    },
                                    presetValues: {'case_status': 'Closed'},
                                    dialogTitle: 'Mark Case as Closed',
                                    headerIcon: Icons.check_circle_outline,
                                    onSave: () {
                                      setState();
                                    },
                                  );
                                }
                              }
                            }
                          },
                          icon: const Icon(
                            Icons.check_circle_outline,
                            size: 18,
                          ),
                          label: const Text('Mark case as closed'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: colorScheme.primary,
                            foregroundColor: colorScheme.onPrimary,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        );
                      }
                    },
                  )
                : null,
            children: [
              buildDetailRow(
                Icons.info_outline,
                'Case Status',
                caseItem.caseStatus ?? 'N/A',
              ),
              if (caseItem.caseStatus == 'Closed') ...[
                if (caseItem.decisionDate != null)
                  buildDetailRow(
                    Icons.event_available_outlined,
                    'Decision Date',
                    '${caseItem.decisionDate!.day}/${caseItem.decisionDate!.month}/${caseItem.decisionDate!.year}',
                  ),
                if (caseItem.verdict != null)
                  buildDetailRow(
                    Icons.verified_outlined,
                    'Verdict',
                    caseItem.verdict,
                  ),
                if (caseItem.finalOrderJudgementFile != null &&
                    caseItem.finalOrderJudgementFile!.isNotEmpty)
                  buildFileDetailRow(
                    Icons.picture_as_pdf_outlined,
                    'Final Order Judgement File',
                    caseItem.finalOrderJudgementFile,
                  ),
              ],
            ],
          ),
          const SizedBox(height: 24),

          // Basic Case Details Card
          SectionCard(
            title: 'Basic Case Information',
            icon: Icons.description_outlined,
            onEdit: (canUpdateCase || isAdmin)
                ? () async {
                    if (!Globals.checkInternetWithToast()) {
                      return;
                    }
                    // Every case type name, for the Case Type dropdown:
                    // fetched on the first edit of the run (names only),
                    // never with the screen.
                    var caseTypeNames = const <String>[];
                    try {
                      caseTypeNames =
                          await SupabaseRefFetchService.allCaseTypeNames();
                    } catch (e) {
                      debugPrint('CaseDetails: case type names: $e');
                    }
                    if (!context.mounted) return;
                    if (selectedCaseId != null) {
                      if (pendingCaseIds.contains(selectedCaseId)) {
                        ToastService.show(
                          'This case is pending approval. You cannot edit Basic Case Information yet.',
                          type: ToastType.error,
                        );
                        return;
                      }
                      final selectedCase = cases.firstWhere(
                        (c) => c.id == selectedCaseId,
                        orElse: () => Case(
                          id: '',
                          createdAt: DateTime.now(),
                          rowDeleted: false,
                        ),
                      );
                      if (selectedCase.id.isNotEmpty) {
                        CaseEditDialog.show(
                          context: context,
                          caseItem: selectedCase,
                          colorScheme: Theme.of(context).colorScheme,
                          textTheme: Theme.of(context).textTheme,
                          fields: [
                            // Same rules as the add form: these fields are optional there, so
                            // they are optional here and a case can always be updated.
                            CaseEditFieldConfig(
                              fieldName: 'case_filling_type',
                              label: 'Filing Type',
                              type: CaseEditFieldType.dropdown,
                              hintText: 'Select Filing Type',
                              dropdownItems: const [
                                DropdownMenuItem(
                                  value: 'New',
                                  child: Text('New'),
                                ),
                                DropdownMenuItem(
                                  value: 'Re-opened',
                                  child: Text('Re-opened'),
                                ),
                              ],
                            ),
                            CaseEditFieldConfig(
                              fieldName: 'case_filling_date',
                              label: 'Filing Date',
                              type: CaseEditFieldType.date,
                              hintText: 'DD/MM/YYYY',
                              icon: Icons.calendar_month_rounded,
                            ),
                            // The cases table stores the case type name (as the add form
                            // saves it), so the dropdown value is the name, not the id.
                            CaseEditFieldConfig(
                              fieldName: 'case_type',
                              label: 'Case Type',
                              type: CaseEditFieldType.dropdown,
                              hintText: 'Select Case Type',
                              showSearch: true,
                              searchHintText: 'Search case types...',
                              dropdownItems: () {
                                final names = [...caseTypeNames];
                                final current = selectedCase.caseType;
                                if (current != null &&
                                    current.isNotEmpty &&
                                    !names.contains(current)) {
                                  names.add(current);
                                }
                                return [
                                  for (final name in names)
                                    DropdownMenuItem<String>(
                                      value: name,
                                      child: Text(name),
                                    ),
                                ];
                              }(),
                            ),
                            CaseEditFieldConfig(
                              fieldName: 'case_number',
                              label: 'Case Number',
                              type: CaseEditFieldType.text,
                              hintText: 'Enter Case Number',
                              isUpperCase: true,
                            ),
                            CaseEditFieldConfig(
                              fieldName: 'diary_no',
                              label: 'Diary Number',
                              type: CaseEditFieldType.text,
                              hintText: 'Enter Diary Number',
                              isOnlyNumber: true,
                            ),
                            CaseEditFieldConfig(
                              fieldName: 'cnr_number',
                              label: 'CNR Number',
                              type: CaseEditFieldType.text,
                              hintText: 'Enter CNR Number',
                              minLength: 16,
                              maxLength: 16,
                              isUpperCaseAlphanumeric: true,
                            ),
                          ],
                          initialValues: {
                            'case_filling_type': selectedCase.caseFillingType,
                            'case_filling_date': selectedCase.caseFillingDate,
                            'case_type': selectedCase.caseType,
                            'case_number': selectedCase.caseNumber,
                            'diary_no': selectedCase.diaryNo,
                            'cnr_number': selectedCase.cnrNumber,
                          },
                          dialogTitle: 'Basic Case Information',
                          headerIcon: Icons.description_outlined,
                          onSave: () {
                            setState();
                          },
                        );
                      }
                    }
                  }
                : null,
            children: [
              if (caseItem.caseFillingType != null)
                buildDetailRow(
                  Icons.folder_outlined,
                  'Filing Type',
                  caseItem.caseFillingType,
                ),
              if (caseItem.caseFillingDate != null)
                buildDetailRow(
                  Icons.calendar_today_outlined,
                  'Filing Date',
                  '${caseItem.caseFillingDate!.day}/${caseItem.caseFillingDate!.month}/${caseItem.caseFillingDate!.year}',
                ),
              if ((caseItem.caseType ?? caseTypeName) != null &&
                  (caseItem.caseType ?? caseTypeName)!.isNotEmpty)
                buildDetailRow(
                  Icons.gavel_outlined,
                  'Case Type',
                  caseItem.caseType ?? caseTypeName,
                ),
              if (caseItem.caseNumber != null)
                buildDetailRow(
                  Icons.numbers_outlined,
                  'Case Number',
                  caseItem.caseNumber,
                ),
              if (caseItem.diaryNo != null)
                buildDetailRow(
                  Icons.receipt_long_outlined,
                  'Diary Number',
                  caseItem.caseFillingDate != null
                      ? '${caseItem.diaryNo}/${caseItem.caseFillingDate!.year}'
                      : caseItem.diaryNo,
                ),
              if (caseItem.cnrNumber != null)
                buildDetailRow(
                  Icons.numbers_outlined,
                  'CNR Number',
                  caseItem.cnrNumber,
                ),
            ],
          ),
          const SizedBox(height: 24),

          // Court Details Card
          SectionCard(
            title: 'Jurisdiction / Court Details',
            icon: Icons.account_balance_rounded,
            onEdit: (canUpdateCase || isAdmin)
                ? () async {
                    if (!Globals.checkInternetWithToast()) {
                      return;
                    }
                    if (selectedCaseId != null) {
                      if (pendingCaseIds.contains(selectedCaseId)) {
                        ToastService.show(
                          'This case is pending approval. You cannot edit Jurisdiction / Court Details yet.',
                          type: ToastType.error,
                        );
                        return;
                      }
                      final selectedCase = cases.firstWhere(
                        (c) => c.id == selectedCaseId,
                        orElse: () => Case(
                          id: '',
                          createdAt: DateTime.now(),
                          rowDeleted: false,
                        ),
                      );
                      if (selectedCase.id.isNotEmpty) {
                        // Check permissions for district / court complex creation
                        bool canCreateCourtComplex = false;
                        final user = Globals.userDetails;
                        final isAdminUser =
                            user?.admin == true ||
                            user?.adminAdvocate == true ||
                            user?.designationId == null;
                        if (isAdminUser) {
                          canCreateCourtComplex = true;
                        } else {
                          try {
                            final courtComplexPerm = await userPermission(
                              'court_complex',
                            );
                            canCreateCourtComplex =
                                courtComplexPerm.hasCanCreate;
                          } catch (_) {
                            canCreateCourtComplex = false;
                          }
                        }

                        if (!context.mounted) return;

                        // Helper: show Add Court Complex dialog
                        void showAddCourtComplexDialog() {
                          if (AppBreakpoints.isCompact(context)) {
                            showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              useSafeArea: true,
                              enableDrag: false,
                              builder: (ctx) => SizedBox(
                                height: MediaQuery.of(ctx).size.height * 0.9,
                                child: AddOrEditCourtComplex(
                                  onCreated: () => Navigator.pop(ctx),
                                ),
                              ),
                            );
                          } else {
                            showGeneralDialog(
                              context: context,
                              barrierDismissible: true,
                              barrierLabel: 'Dismiss',
                              barrierColor: Colors.black.withValues(alpha: 0.5),
                              transitionDuration: const Duration(
                                milliseconds: 300,
                              ),
                              pageBuilder:
                                  (ctx, animation, secondaryAnimation) => Align(
                                    alignment: Alignment.centerRight,
                                    child: Material(
                                      color: Colors.transparent,
                                      child: SizedBox(
                                        width: 500,
                                        height: double.infinity,
                                        child: AddOrEditCourtComplex(
                                          onCreated: () => Navigator.pop(ctx),
                                        ),
                                      ),
                                    ),
                                  ),
                              transitionBuilder:
                                  (ctx, animation, secondaryAnimation, child) {
                                    return SlideTransition(
                                      position:
                                          Tween<Offset>(
                                            begin: const Offset(1, 0),
                                            end: Offset.zero,
                                          ).animate(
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

                        CaseJurisdictionEdit.show(
                          context: context,
                          caseItem: selectedCase,
                          canCreateCourtComplex: canCreateCourtComplex,
                          onAddCourtComplex: showAddCourtComplexDialog,
                          onSave: () {
                            setState();
                          },
                        );
                      }
                    }
                  }
                : null,
            children: [
              if (caseItem.court != null && caseItem.court!.isNotEmpty)
                buildDetailRow(
                  Icons.account_balance_rounded,
                  'Court',
                  caseItem.court,
                ),
              if (caseItem.highCourt != null && caseItem.highCourt!.isNotEmpty)
                buildDetailRow(
                  Icons.account_balance_outlined,
                  'High Court',
                  caseItem.highCourt,
                ),
              if (caseItem.court == 'Consumer Forum')
                ..._consumerForumRows(caseItem)
              else ...[
                if (caseItem.tribunal != null && caseItem.tribunal!.isNotEmpty)
                  buildDetailRow(
                    Icons.gavel_rounded,
                    'Tribunal',
                    caseItem.tribunal,
                  ),
                if (caseItem.tribunalLocation != null &&
                    caseItem.tribunalLocation!.isNotEmpty)
                  buildDetailRow(
                    Icons.location_on_outlined,
                    'Location',
                    caseItem.tribunalLocation,
                  ),
                if (caseItem.bench != null && caseItem.bench!.isNotEmpty)
                  buildDetailRow(
                    Icons.account_balance_outlined,
                    'Bench',
                    caseItem.bench,
                  ),
                if (caseItem.subBench != null && caseItem.subBench!.isNotEmpty)
                  buildDetailRow(
                    Icons.domain_outlined,
                    'District Commission',
                    caseItem.subBench,
                  ),
              ],
              if (caseItem.state != null && caseItem.state!.isNotEmpty)
                buildDetailRow(
                  Icons.location_on_outlined,
                  'State',
                  caseItem.state,
                ),
              if ((caseItem.district ?? districtName) != null &&
                  (caseItem.district ?? districtName)!.isNotEmpty)
                buildDetailRow(
                  Icons.map_outlined,
                  'District',
                  caseItem.district ?? districtName,
                ),
              if ((caseItem.courtComplex ?? courtComplexName) != null &&
                  (caseItem.courtComplex ?? courtComplexName)!.isNotEmpty)
                buildDetailRow(
                  Icons.business_outlined,
                  'Court Complex',
                  caseItem.courtComplex ?? courtComplexName,
                ),
              if (caseItem.courtNumber != null &&
                  caseItem.courtNumber!.isNotEmpty)
                buildDetailRow(
                  Icons.meeting_room_outlined,
                  'Court Number',
                  caseItem.courtNumber,
                ),
              if (caseItem.judge != null && caseItem.judge!.isNotEmpty)
                buildDetailRow(Icons.person_outlined, 'Judge', caseItem.judge),
            ],
          ),
          const SizedBox(height: 24),

          // Investigation Details Card
          // Shown when there is data, or to editors so details left empty at
          // creation can be added later.
          if (_hasInvestigationDetails(caseItem) || canUpdateCase || isAdmin)
            SectionCard(
              title: 'Investigation Details',
              icon: Icons.manage_search_rounded,
              onEdit: (canUpdateCase || isAdmin)
                  ? () {
                      if (!Globals.checkInternetWithToast()) return;
                      if (selectedCaseId != null) {
                        if (pendingCaseIds.contains(selectedCaseId)) {
                          ToastService.show(
                            'This case is pending approval. You cannot edit Investigation Details yet.',
                            type: ToastType.error,
                          );
                          return;
                        }
                        handleEditClick?.call(
                          selectedCaseId!,
                          'Investigation Details',
                        );
                      }
                    }
                  : null,
              children: [
                if (caseItem.policeStation != null)
                  buildDetailRow(
                    Icons.local_police_outlined,
                    'Police Station',
                    caseItem.policeStation,
                  ),
                if (caseItem.firNumber != null)
                  buildDetailRow(
                    Icons.tag_outlined,
                    'FIR Number',
                    caseItem.firNumber,
                  ),
                if (caseItem.underSection != null)
                  buildDetailRow(
                    Icons.gavel_rounded,
                    'Under Section',
                    caseItem.underSection,
                  ),
                if (caseItem.investigationOfficer != null)
                  buildDetailRow(
                    Icons.badge_outlined,
                    'Investigation Officer',
                    caseItem.investigationOfficer,
                  ),
                if (caseItem.investigationOfficerContactNumber != null)
                  buildDetailRow(
                    Icons.phone_outlined,
                    'Officer Contact',
                    caseItem.investigationOfficerContactNumber,
                  ),
                if (!_hasInvestigationDetails(caseItem))
                  Text(
                    'No investigation details added',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
              ],
            ),
          if (_hasInvestigationDetails(caseItem) || canUpdateCase || isAdmin)
            const SizedBox(height: 24),

          // Parties & Representation Card
          SectionCard(
            title: 'Proceedings & Representation',
            icon: Icons.gavel,
            onEdit: (canUpdateCase || isAdmin)
                ? () {
                    if (!Globals.checkInternetWithToast()) {
                      return;
                    }
                    if (selectedCaseId != null) {
                      handleEditClick?.call(
                        selectedCaseId!,
                        'Proceedings & Representation',
                      );
                    }
                  }
                : null,
            children: [
              buildDetailRow(
                Icons.account_circle_outlined,
                'Court Proceeding',
                courtProceeding ?? 'N/A',
              ),
              if (courtProceeding != null) ...[
                const SizedBox(height: 8),
                // Always show Applicant first
                buildProceedingsNestedCard(
                  context,
                  title: 'Applicant Details',
                  icon: Icons.person_rounded,
                  iconColor: colorScheme.tertiary,
                  isApplicant: true,
                  showStar: courtProceeding == 'Applicant',
                  caseItem: caseItem,
                  theme: theme,
                  colorScheme: colorScheme,
                ),
                const SizedBox(height: 8),
                // Then show Respondent
                buildProceedingsNestedCard(
                  context,
                  title: 'Respondent Details',
                  icon: Icons.person_rounded,
                  iconColor: colorScheme.tertiary,
                  isApplicant: false,
                  showStar: courtProceeding == 'Respondent',
                  caseItem: caseItem,
                  theme: theme,
                  colorScheme: colorScheme,
                ),
              ],
            ],
          ),

          // Hearing Dates Timeline
          const SizedBox(height: 24),
          buildHearingTimeline(context, theme, colorScheme, caseItem.id),
        ],
      ),
    );
  }
}
