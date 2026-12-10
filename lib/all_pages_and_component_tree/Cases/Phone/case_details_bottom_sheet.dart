import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';

import '../Common/case_details.dart';
import '../../../database/database.dart';

class CaseDetailsBottomSheet extends StatefulWidget {
  final Case caseItem;
  final Map<String, String?> names;
  final List<Client> clients;
  final List<AppUser> users;
  final List<Map<String, dynamic>> courtComplexes;
  final List<District> districts;
  final List<HearingDate> hearingDates;
  final List<Case> cases;
  final List<String> pendingCaseIds;
  final bool canUpdateCase;
  final bool isAdmin;
  final Permission? casePermission;
  final VoidCallback onDataChanged;

  // Builder callbacks from parent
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

  const CaseDetailsBottomSheet({
    super.key,
    required this.caseItem,
    required this.names,
    required this.clients,
    required this.users,
    required this.courtComplexes,
    required this.districts,
    required this.hearingDates,
    required this.cases,
    required this.pendingCaseIds,
    required this.canUpdateCase,
    required this.isAdmin,
    required this.casePermission,
    required this.onDataChanged,
    required this.buildDetailRow,
    required this.buildFileDetailRow,
    required this.buildHearingTimeline,
    required this.buildProceedingsNestedCard,
    this.handleEditClick,
  });

  @override
  State<CaseDetailsBottomSheet> createState() => _CaseDetailsBottomSheetState();
}

class _CaseDetailsBottomSheetState extends State<CaseDetailsBottomSheet> {
  Map<String, dynamic>? _hearingDateInfo;
  bool _isOngoing = true;

  @override
  void initState() {
    super.initState();
    _refreshHearingInfo();
  }

  void _refreshHearingInfo() {
    final caseItem = widget.caseItem;
    _isOngoing = caseItem.caseStatus != 'Closed';

    if (_isOngoing) {
      final caseHearingDates = widget.hearingDates
          .where((h) => h.caseId == caseItem.id && h.date != null)
          .toList();

      if (caseHearingDates.isEmpty) {
        _hearingDateInfo = {
          'date': 'N/A',
          'isNext': true,
          'showButton': true,
          'needsNextDate': true,
        };
      } else {
        caseHearingDates.sort((a, b) => a.date!.compareTo(b.date!));
        final hearingDate = caseHearingDates.last.date!;
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final hearingDateOnly = DateTime(
          hearingDate.year,
          hearingDate.month,
          hearingDate.day,
        );
        final isNext = hearingDateOnly.isAfter(today);
        final showButton = !today.isBefore(hearingDateOnly);

        _hearingDateInfo = {
          'date': '${hearingDate.day}/${hearingDate.month}/${hearingDate.year}',
          'isNext': isNext,
          'showButton': showButton,
          'needsNextDate': hearingDateOnly.isBefore(today),
        };
      }
    } else {
      _hearingDateInfo = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isCompact = AppBreakpoints.isCompact(context);

    return DraggableScrollableSheet(
      initialChildSize: isCompact ? 0.9 : 1,
      minChildSize: isCompact ? 0.5 : 1,
      maxChildSize: isCompact ? 0.95 : 1,
      builder: (context, scrollController) => SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: isCompact
                ? const BorderRadius.vertical(top: Radius.circular(20))
                : const BorderRadius.horizontal(left: Radius.circular(20)),
          ),
          child: Column(
            children: [
              // Drag handle
              if (isCompact)
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colorScheme.outline.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              Expanded(
                child: GestureDetector(
                  onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                  behavior: HitTestBehavior.opaque,
                  child: SingleChildScrollView(
                    controller: scrollController,
                    padding: const EdgeInsets.all(16),
                    child: CaseDetailsWidget(
                      caseItem: widget.caseItem,
                      theme: theme,
                      colorScheme: colorScheme,
                      names: widget.names,
                      isOngoing: _isOngoing,
                      hearingDateInfo: _hearingDateInfo,
                      canUpdateCase: widget.canUpdateCase,
                      isAdmin: widget.isAdmin,
                      pendingCaseIds: widget.pendingCaseIds,
                      selectedCaseId: widget.caseItem.id,
                      cases: widget.cases,
                      hearingDates: widget.hearingDates,
                      setState: () => setState(() {}),
                      buildDetailRow: widget.buildDetailRow,
                      buildFileDetailRow: widget.buildFileDetailRow,
                      buildHearingTimeline: widget.buildHearingTimeline,
                      buildProceedingsNestedCard:
                          widget.buildProceedingsNestedCard,
                      handleEditClick: widget.handleEditClick,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
