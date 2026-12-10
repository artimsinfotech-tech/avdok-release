import 'package:material_ui/material_ui.dart';
import '../../../database/sync_to_drift_and_subscribe.dart' show SyncOnDemand;
import '../../../../database/database.dart';
import 'Functions/uuid_resolver.dart';

/// Builds a rich, card-based hearing date detail UI for approvals.
/// Used in both web and phone views for consistent hearing date display.
class HearingDateDetailContent extends StatefulWidget {
  final Map<String, dynamic> data;
  final Map<String, dynamic>? oldData; // For comparison in update mode
  final String? approvalStatus; // Approval status: pending, approved, denied
  final String? approvalType; // Approval type: insert, update, delete
  final bool isNewPanel; // True if this is the new/updated data panel

  const HearingDateDetailContent({
    super.key,
    required this.data,
    this.oldData,
    this.approvalStatus,
    this.approvalType,
    this.isNewPanel = false,
  });

  @override
  State<HearingDateDetailContent> createState() =>
      _HearingDateDetailContentState();
}

class _HearingDateDetailContentState extends State<HearingDateDetailContent> {
  Map<String, dynamic> _caseData = {};

  @override
  void initState() {
    super.initState();
    _loadCaseDetails();
  }

  Future<void> _loadCaseDetails() async {
    // Check if case info is already in the data (new approvals)
    if (widget.data['case_number'] != null ||
        widget.data['applicant_name'] != null) {
      setState(() {
        _caseData = widget.data;
      });
      return;
    }

    // For old approvals, fetch case details from database using case_id
    // Check for _raw first (from UuidResolver) to ensure we have the UUID
    final caseId = (widget.data['case_id_raw'] ?? widget.data['case_id'])
        ?.toString();
    if (caseId == null || caseId.isEmpty || !_isUuidFormat(caseId)) {
      return;
    }

    try {
      // Partial sync: an old case may not be on this device yet.
      await SyncOnDemand.ensureRows('cases', [caseId]);
      if (!mounted) return;
      final db = AppDatabase.instance;
      final cases = await (db.select(
        db.cases,
      )..where((t) => t.id.equals(caseId))).get();

      if (cases.isNotEmpty) {
        final caseItem = cases.first;
        final courtProceeding = caseItem.courtProceeding;

        // Logic: if proceeding for == Applicant..then fetch from applicant_client_id....else from ..applicant_name
        String finalApplicantName;
        if (courtProceeding == 'Applicant') {
          finalApplicantName = await UuidResolver.resolve(
            'applicant_client_id',
            caseItem.applicantClientId ?? '',
          );
        } else {
          finalApplicantName = caseItem.applicantName ?? '';
        }

        // Same for respondent
        String finalRespondentName;
        if (courtProceeding == 'Respondent') {
          finalRespondentName = await UuidResolver.resolve(
            'respondent_client_id',
            caseItem.respondentClientId ?? '',
          );
        } else {
          finalRespondentName = caseItem.respondentName ?? '';
        }

        setState(() {
          _caseData = {
            'case_number': caseItem.caseNumber,
            'court_proceeding': courtProceeding,
            'applicant_name': finalApplicantName,
            'applicant_client_id': finalApplicantName,
            'respondent_name': finalRespondentName,
            'respondent_client_id': finalRespondentName,
          };
        });
      } else {
        // Not found
      }
    } catch (e) {
      debugPrint('Error loading case details: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    // Normalize the data: map 'hearing_date' to 'date' for delete approvals
    final normalizedData = Map<String, dynamic>.from(widget.data);
    if (normalizedData['hearing_date'] != null &&
        normalizedData['date'] == null) {
      normalizedData['date'] = normalizedData['hearing_date'];
    }

    // Use _caseData if loaded, merged with normalizedData to ensure all fields are available
    final displayData = {...normalizedData, ..._caseData};

    // Debug: print available keys in data
    debugPrint('=== HearingDateDetailContent Data Keys ===');
    debugPrint('Data keys: ${widget.data.keys.toList()}');
    debugPrint('case_number: ${widget.data['case_number']}');
    debugPrint('court_proceeding: ${widget.data['court_proceeding']}');
    debugPrint('applicant_name: ${widget.data['applicant_name']}');
    debugPrint('applicant_client_id: ${widget.data['applicant_client_id']}');
    debugPrint('respondent_name: ${widget.data['respondent_name']}');
    debugPrint('respondent_client_id: ${widget.data['respondent_client_id']}');
    debugPrint('date: ${widget.data['date']}');
    debugPrint('hearing_mode: ${widget.data['hearing_mode']}');
    debugPrint('assigned_to: ${widget.data['assigned_to']}');
    debugPrint('summary: ${widget.data['summary']}');
    debugPrint('==========================================');

    // Extract hearing date fields
    final hearingDate = displayData['date'];
    final hearingMode = displayData['hearing_mode']?.toString();
    final assignedTo = displayData['assigned_to']?.toString();
    final summary = displayData['summary']?.toString();
    final lastHearingDateId = displayData['last_hearing_date_id']?.toString();

    // Check if the hearing date is in the past
    bool isHearingDateInPast = false;
    if (hearingDate != null) {
      DateTime? parsedDate;
      if (hearingDate is DateTime) {
        parsedDate = hearingDate;
      } else if (hearingDate is int) {
        parsedDate = DateTime.fromMillisecondsSinceEpoch(hearingDate);
      } else if (hearingDate is String) {
        final timestamp = int.tryParse(hearingDate);
        if (timestamp != null) {
          parsedDate = DateTime.fromMillisecondsSinceEpoch(timestamp);
        } else {
          parsedDate = DateTime.tryParse(hearingDate);
        }
      }
      if (parsedDate != null) {
        final today = DateTime.now();
        final todayDate = DateTime(today.year, today.month, today.day);
        final hearingDateOnly = DateTime(
          parsedDate.year,
          parsedDate.month,
          parsedDate.day,
        );
        isHearingDateInPast =
            hearingDateOnly.isBefore(todayDate) ||
            hearingDateOnly.isAtSameMomentAs(todayDate);
      }
    }

    // Extract case information from the data
    // Use case_number if available, otherwise use resolved case_id
    final caseNumber = (displayData['case_number'] ?? displayData['case_id'])
        ?.toString();
    final courtProceeding = displayData['court_proceeding']?.toString();

    // After UuidResolver resolution, _id fields contain display names
    // Use the same resolution logic as case_detail_content.dart
    final applicantName = _resolveCasePartyName(
      displayData,
      nameKey: 'applicant_name',
      clientIdKey: 'applicant_client_id',
      partyType: 'Applicant',
    );
    final respondentName = _resolveCasePartyName(
      displayData,
      nameKey: 'respondent_name',
      clientIdKey: 'respondent_client_id',
      partyType: 'Respondent',
    );

    debugPrint('Resolved applicantName: $applicantName');
    debugPrint('Resolved respondentName: $respondentName');
    debugPrint('==========================================');

    // Add UuidResolver import to ensure it's available
    // (It's already used in _loadCaseDetails but good to be explicit if needed)

    // Helper to check if a field has changed
    bool isFieldChanged(String key) {
      if (widget.oldData == null) return false;
      final newValue = displayData[key]?.toString();
      final oldValue = widget.oldData![key]?.toString();
      return newValue != oldValue;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Case Title Header
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.8),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (caseNumber != null)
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
                        caseNumber,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: Colors.blue.shade700,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  if (caseNumber != null) const SizedBox(width: 12),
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
        const SizedBox(height: 16),

        // Last Hearing Information Card (if exists)
        if (lastHearingDateId != null && lastHearingDateId.isNotEmpty)
          _buildHearingFormCard(
            context,
            theme,
            colorScheme,
            title: 'Last Hearing Information',
            icon: Icons.history,
            children: [
              _buildHearingDetailRow(
                context,
                theme,
                colorScheme,
                Icons.calendar_today_outlined,
                'Date',
                _formatValue(
                  hearingDate,
                ), // This would be the last hearing date if available
                isChanged: isFieldChanged('last_hearing_date_id'),
              ),
              if (summary != null && summary.isNotEmpty)
                _buildHearingDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.notes_outlined,
                  'Summary',
                  summary,
                  isChanged: isFieldChanged('summary'),
                ),
            ],
          ),
        const SizedBox(height: 16),

        // Hearing Information Card (dynamic title based on approval type)
        _buildHearingFormCard(
          context,
          theme,
          colorScheme,
          title: widget.approvalType == 'Update'
              ? 'Hearing Information'
              : 'Next Hearing Information',
          icon: Icons.event_available_outlined,
          children: [
            _buildHearingDetailRow(
              context,
              theme,
              colorScheme,
              Icons.event_outlined,
              'Hearing Date',
              _formatValue(hearingDate),
              isChanged: isFieldChanged('date'),
            ),
            if (hearingMode != null)
              _buildHearingDetailRow(
                context,
                theme,
                colorScheme,
                Icons.video_call_outlined,
                'Hearing Mode',
                hearingMode,
                isChanged: isFieldChanged('hearing_mode'),
              ),
            // Show summary if date is in the past or today
            if (isHearingDateInPast && summary != null && summary.isNotEmpty)
              _buildHearingDetailRow(
                context,
                theme,
                colorScheme,
                Icons.notes_outlined,
                'Hearing Summary',
                summary,
                isChanged: isFieldChanged('summary'),
              ),
            if (assignedTo != null)
              _buildHearingDetailRow(
                context,
                theme,
                colorScheme,
                Icons.person_outlined,
                'Assigned Advocate',
                assignedTo,
                isChanged: isFieldChanged('assigned_to'),
              ),
          ],
        ),
      ],
    );
  }

  String _formatValue(dynamic value) {
    if (value == null) return 'N/A';

    // Handle DateTime object
    if (value is DateTime) {
      return '${value.day.toString().padLeft(2, '0')}/${value.month.toString().padLeft(2, '0')}/${value.year}';
    }

    // Handle Unix timestamp in milliseconds (int)
    if (value is int) {
      final dateTime = DateTime.fromMillisecondsSinceEpoch(value);
      return '${dateTime.day.toString().padLeft(2, '0')}/${dateTime.month.toString().padLeft(2, '0')}/${dateTime.year}';
    }

    // Handle Unix timestamp in milliseconds (double)
    if (value is double) {
      final dateTime = DateTime.fromMillisecondsSinceEpoch(value.toInt());
      return '${dateTime.day.toString().padLeft(2, '0')}/${dateTime.month.toString().padLeft(2, '0')}/${dateTime.year}';
    }

    // Handle string values
    if (value is String) {
      // Try to parse as number first (Unix timestamp)
      final timestamp = int.tryParse(value);
      if (timestamp != null) {
        final dateTime = DateTime.fromMillisecondsSinceEpoch(timestamp);
        return '${dateTime.day.toString().padLeft(2, '0')}/${dateTime.month.toString().padLeft(2, '0')}/${dateTime.year}';
      }

      // Try to parse as ISO 8601 date string
      final parsed = DateTime.tryParse(value);
      if (parsed != null) {
        return '${parsed.day.toString().padLeft(2, '0')}/${parsed.month.toString().padLeft(2, '0')}/${parsed.year}';
      }

      // Already in DD/MM/YYYY format
      if (RegExp(r'^\d{2}/\d{2}/\d{4}$').hasMatch(value)) {
        return value;
      }
    }

    return value.toString();
  }

  /// Resolves a party name from case data.
  /// Logic: if proceeding for == partyType..then fetch from clientIdKey....else from ..nameKey
  String _resolveCasePartyName(
    Map<String, dynamic> data, {
    required String nameKey,
    required String clientIdKey,
    required String partyType,
  }) {
    final courtProceeding = data['court_proceeding']?.toString();

    // If it's the party we represent, prefer the client ID (resolved to name)
    if (courtProceeding == partyType) {
      final clientName = data[clientIdKey]?.toString();
      if (clientName != null &&
          clientName.isNotEmpty &&
          !_isUuidFormat(clientName)) {
        return clientName;
      }
    }

    // Otherwise prefer the name field
    final name = data[nameKey]?.toString();
    if (name != null && name.isNotEmpty && !_isUuidFormat(name)) {
      return name;
    }

    // Fallback: try the other field if the preferred one is empty or still a UUID
    final clientName = data[clientIdKey]?.toString();
    if (clientName != null &&
        clientName.isNotEmpty &&
        !_isUuidFormat(clientName)) {
      return clientName;
    }

    return name?.isNotEmpty == true ? name! : 'N/A';
  }

  /// Checks if a string looks like a UUID.
  bool _isUuidFormat(String value) {
    final uuidRegex = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      caseSensitive: false,
    );
    return uuidRegex.hasMatch(value);
  }

  Widget _buildHearingDetailRow(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    IconData icon,
    String label,
    String? value, {
    bool isChanged = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: isChanged ? const EdgeInsets.all(8) : null,
        decoration: isChanged
            ? BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: colorScheme.primary.withValues(alpha: 0.3),
                ),
              )
            : null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: 12),
            SizedBox(
              width: 140,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$label:',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (isChanged) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.circle, size: 6, color: colorScheme.primary),
                  ],
                ],
              ),
            ),
            Expanded(
              child: Text(
                value?.isNotEmpty == true ? value! : 'N/A',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.7),
                  fontWeight: isChanged ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHearingFormCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme, {
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: colorScheme.tertiary, size: 20),
              const SizedBox(width: 8),
              Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.8), height: 1),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }
}
