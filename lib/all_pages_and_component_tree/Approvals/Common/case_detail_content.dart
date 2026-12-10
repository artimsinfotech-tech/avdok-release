import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import '../../../Global/widgets/pdf_viewer.dart';
import '../../../Global/toast/toast_service.dart';

/// Builds a rich, card-based case detail UI for approvals.
/// Used in both web and phone views for consistent case display.
class CaseDetailContent extends StatelessWidget {
  final Map<String, dynamic> data;
  final Map<String, dynamic>? oldData; // For comparison in update mode
  final String? approvalStatus; // Approval status: pending, approved, denied
  final String? approvalType; // Approval type: insert, update, delete
  final bool isNewPanel; // True if this is the new/updated data panel

  const CaseDetailContent({
    super.key,
    required this.data,
    this.oldData,
    this.approvalStatus,
    this.approvalType,
    this.isNewPanel = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final caseNumber = data['case_number']?.toString() ?? 'N/A';
    final caseStatus = data['case_status']?.toString() ?? 'N/A';
    final courtProceeding = data['court_proceeding']?.toString();

    // After UuidResolver resolution, _id fields contain display names
    final applicantName = _resolveCasePartyName(
      data,
      nameKey: 'applicant_name',
      clientIdKey: 'applicant_client_id',
    );
    final respondentName = _resolveCasePartyName(
      data,
      nameKey: 'respondent_name',
      clientIdKey: 'respondent_client_id',
    );
    final applicantAddress = data['applicant_address']?.toString();
    final applicantContact = data['applicant_contact_number']?.toString();
    final applicantAdvocate = _resolveCaseAdvocateName(
      data,
      nameKey: 'applicant_advocate_name',
      advocateIdKey: 'applicant_advocate_id',
    );
    final respondentAddress = data['respondent_address']?.toString();
    final respondentContact = data['respondent_contact_number']?.toString();
    final respondentAdvocate = _resolveCaseAdvocateName(
      data,
      nameKey: 'respondent_advocate_name',
      advocateIdKey: 'respondent_advocate_id',
    );

    // Helper to check if a field has changed
    bool isFieldChanged(String key) {
      if (oldData == null) return false;
      final newValue = data[key]?.toString();
      final oldValue = oldData![key]?.toString();
      return newValue != oldValue;
    }

    // Helper to get old hearings data
    List<Map<String, dynamic>>? getOldHearings() {
      if (oldData == null) return null;

      final oldHearingData = oldData!['hearings'] ?? oldData!['hearing_dates'];
      if (oldHearingData is String) {
        try {
          final decoded = jsonDecode(oldHearingData);
          if (decoded is List) {
            return decoded.whereType<Map<String, dynamic>>().toList();
          }
        } catch (_) {}
      } else if (oldHearingData is List) {
        return oldHearingData.whereType<Map<String, dynamic>>().toList();
      }
      return null;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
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
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color:
                          (caseStatus == 'Closed'
                                  ? Colors.green
                                  : Colors.orange)
                              .withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color:
                            (caseStatus == 'Closed'
                                    ? Colors.green
                                    : Colors.orange)
                                .withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      caseStatus,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: caseStatus == 'Closed'
                            ? Colors.green
                            : Colors.orange,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: applicantName,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    if (courtProceeding == 'Applicant')
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Icon(
                            Icons.star_rounded,
                            size: 20,
                            color: Colors.amber.shade700,
                          ),
                        ),
                      ),
                    TextSpan(
                      text: '  vs  ',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    TextSpan(
                      text: respondentName,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    if (courtProceeding == 'Respondent')
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Icon(
                            Icons.star_rounded,
                            size: 20,
                            color: Colors.amber.shade700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Case Status & Verdict (for closed and ongoing cases)
        if (caseStatus == 'Closed' || caseStatus == 'Ongoing')
          _buildCaseFormCard(
            context,
            theme,
            colorScheme,
            title: 'Case Status & Verdict',
            icon: Icons.verified_outlined,
            children: [
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.info_outline,
                'Case Status',
                caseStatus,
                isChanged: isFieldChanged('case_status'),
              ),
              if (caseStatus == 'Closed') ...[
                if (data['decision_date'] != null)
                  _buildCaseDetailRow(
                    context,
                    theme,
                    colorScheme,
                    Icons.event_available_outlined,
                    'Decision Date',
                    _formatValue(data['decision_date']),
                    isChanged: isFieldChanged('decision_date'),
                  ),
                if (data['verdict'] != null)
                  _buildCaseDetailRow(
                    context,
                    theme,
                    colorScheme,
                    Icons.verified_outlined,
                    'Verdict',
                    data['verdict']?.toString(),
                    isChanged: isFieldChanged('verdict'),
                  ),
                if (data['final_order_judgement_file'] != null)
                  _buildCaseDetailRowWithButton(
                    context,
                    theme,
                    colorScheme,
                    Icons.picture_as_pdf_outlined,
                    'Final Order Judgement File',
                    data['final_order_judgement_file']?.toString(),
                    isChanged: isFieldChanged('final_order_judgement_file'),
                    approvalStatus: approvalStatus,
                    approvalType: approvalType,
                    isNewPanel: isNewPanel,
                  ),
              ],
            ],
          ),
        const SizedBox(height: 16),

        // Basic Case Information
        _buildCaseFormCard(
          context,
          theme,
          colorScheme,
          title: 'Basic Case Information',
          icon: Icons.description_outlined,
          children: [
            if (data['case_filling_type'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.folder_outlined,
                'Filing Type',
                data['case_filling_type']?.toString(),
                isChanged: isFieldChanged('case_filling_type'),
              ),
            if (data['case_filling_date'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.calendar_today_outlined,
                'Filing Date',
                _formatValue(data['case_filling_date']),
                isChanged: isFieldChanged('case_filling_date'),
              ),
            if (data['case_type'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.gavel_outlined,
                'Case Type',
                data['case_type']?.toString(),
                isChanged: isFieldChanged('case_type'),
              ),
            _buildCaseDetailRow(
              context,
              theme,
              colorScheme,
              Icons.numbers_outlined,
              'Case Number',
              data['case_number']?.toString(),
              isChanged: isFieldChanged('case_number'),
            ),
            if (data['diary_no'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.receipt_long_outlined,
                'Diary Number',
                data['case_filling_date'] != null
                    ? '${data['diary_no']}/${_extractYear(data['case_filling_date'])}'
                    : data['diary_no']?.toString(),
                isChanged: isFieldChanged('diary_no'),
              ),
            if (data['cnr_number'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.numbers_outlined,
                'CNR Number',
                data['cnr_number']?.toString(),
                isChanged: isFieldChanged('cnr_number'),
              ),
          ],
        ),
        const SizedBox(height: 16),

        // Jurisdiction / Court Details
        _buildCaseFormCard(
          context,
          theme,
          colorScheme,
          title: 'Jurisdiction / Court Details',
          icon: Icons.account_balance_rounded,
          children: [
            if (data['court'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.account_balance_rounded,
                'Court',
                data['court']?.toString(),
                isChanged: isFieldChanged('court'),
              ),
            if (data['high_court'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.account_balance_outlined,
                'High Court',
                data['high_court']?.toString(),
                isChanged: isFieldChanged('high_court'),
              ),
            if (data['tribunal'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.gavel_rounded,
                data['court'] == 'Consumer Forum' ? 'Forum' : 'Tribunal',
                data['tribunal']?.toString(),
                isChanged: isFieldChanged('tribunal'),
              ),
            if (data['bench'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.account_balance_outlined,
                data['court'] == 'Consumer Forum' ? 'State' : 'Bench',
                data['bench']?.toString(),
                isChanged: isFieldChanged('bench'),
              ),
            if (data['sub_bench'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.domain_outlined,
                data['court'] == 'Consumer Forum'
                    ? 'District Forum'
                    : 'Sub Bench',
                data['sub_bench']?.toString(),
                isChanged: isFieldChanged('sub_bench'),
              ),
            if (data['state'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.location_on_outlined,
                'State',
                data['state']?.toString(),
                isChanged: isFieldChanged('state'),
              ),
            if (data['district'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.map_outlined,
                'District',
                data['district']?.toString(),
                isChanged: isFieldChanged('district'),
              ),
            if (data['court_complex'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.business_outlined,
                'Court Complex',
                data['court_complex']?.toString(),
                isChanged: isFieldChanged('court_complex'),
              ),
            if (data['district_id'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.map_outlined,
                'District',
                data['district_id']?.toString(),
                isChanged: isFieldChanged('district_id'),
              ),
            if (data['court_complex_id'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.business_outlined,
                'Court Complex',
                data['court_complex_id']?.toString(),
                isChanged: isFieldChanged('court_complex_id'),
              ),
            if (data['court_number'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.meeting_room_outlined,
                'Court Number',
                data['court_number']?.toString(),
                isChanged: isFieldChanged('court_number'),
              ),
            if (data['judge'] != null)
              _buildCaseDetailRow(
                context,
                theme,
                colorScheme,
                Icons.person_outlined,
                'Judge',
                data['judge']?.toString(),
                isChanged: isFieldChanged('judge'),
              ),
          ],
        ),
        const SizedBox(height: 16),

        // Investigation Details
        if (data['police_station'] != null ||
            data['fir_number'] != null ||
            data['under_section'] != null ||
            data['investigation_officer'] != null ||
            data['investigation_officer_contact_number'] != null)
          _buildCaseFormCard(
            context,
            theme,
            colorScheme,
            title: 'Investigation Details',
            icon: Icons.manage_search_rounded,
            children: [
              if (data['police_station'] != null)
                _buildCaseDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.local_police_outlined,
                  'Police Station',
                  data['police_station']?.toString(),
                  isChanged: isFieldChanged('police_station'),
                ),
              if (data['fir_number'] != null)
                _buildCaseDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.tag_outlined,
                  'FIR Number',
                  data['fir_number']?.toString(),
                  isChanged: isFieldChanged('fir_number'),
                ),
              if (data['under_section'] != null)
                _buildCaseDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.gavel_rounded,
                  'Under Section',
                  data['under_section']?.toString(),
                  isChanged: isFieldChanged('under_section'),
                ),
              if (data['investigation_officer'] != null)
                _buildCaseDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.badge_outlined,
                  'Investigation Officer',
                  data['investigation_officer']?.toString(),
                  isChanged: isFieldChanged('investigation_officer'),
                ),
              if (data['investigation_officer_contact_number'] != null)
                _buildCaseDetailRow(
                  context,
                  theme,
                  colorScheme,
                  Icons.phone_outlined,
                  'Officer Contact',
                  data['investigation_officer_contact_number']?.toString(),
                  isChanged: isFieldChanged(
                    'investigation_officer_contact_number',
                  ),
                ),
            ],
          ),
        if (data['police_station'] != null ||
            data['fir_number'] != null ||
            data['under_section'] != null ||
            data['investigation_officer'] != null ||
            data['investigation_officer_contact_number'] != null)
          const SizedBox(height: 16),

        // Proceedings & Representation
        _buildCaseFormCard(
          context,
          theme,
          colorScheme,
          title: 'Proceedings & Representation',
          icon: Icons.gavel,
          children: [
            _buildCaseDetailRow(
              context,
              theme,
              colorScheme,
              Icons.account_circle_outlined,
              'Court Proceeding',
              courtProceeding ?? 'N/A',
              isChanged: isFieldChanged('court_proceeding'),
            ),
            if (courtProceeding != null) ...[
              const SizedBox(height: 8),
              // Applicant Details
              _buildCasePartyCard(
                context,
                theme,
                colorScheme,
                title: 'Applicant Details',
                icon: Icons.person_rounded,
                showStar: courtProceeding == 'Applicant',
                name: applicantName,
                address: applicantAddress,
                contact: applicantContact,
                advocate: applicantAdvocate,
                changedFields: {
                  'name':
                      isFieldChanged('applicant_client_id') ||
                      isFieldChanged('applicant_name'),
                  'address': isFieldChanged('applicant_address'),
                  'contact': isFieldChanged('applicant_contact_number'),
                  'advocate':
                      isFieldChanged('applicant_advocate_id') ||
                      isFieldChanged('applicant_advocate_name'),
                },
              ),
              const SizedBox(height: 8),
              // Respondent Details
              _buildCasePartyCard(
                context,
                theme,
                colorScheme,
                title: 'Respondent Details',
                icon: Icons.person_rounded,
                showStar: courtProceeding == 'Respondent',
                name: respondentName,
                address: respondentAddress,
                contact: respondentContact,
                advocate: respondentAdvocate,
                changedFields: {
                  'name':
                      isFieldChanged('respondent_client_id') ||
                      isFieldChanged('respondent_name'),
                  'address': isFieldChanged('respondent_address'),
                  'contact': isFieldChanged('respondent_contact_number'),
                  'advocate':
                      isFieldChanged('respondent_advocate_id') ||
                      isFieldChanged('respondent_advocate_name'),
                },
              ),
            ],
          ],
        ),

        // Hearing History
        const SizedBox(height: 16),
        _buildCaseHearingHistory(
          context,
          theme,
          colorScheme,
          data,
          oldHearings: getOldHearings(),
        ),
      ],
    );
  }

  /// Resolves a party name from case data.
  /// After UuidResolver resolution, _id fields contain display names.
  String _resolveCasePartyName(
    Map<String, dynamic> data, {
    required String nameKey,
    required String clientIdKey,
  }) {
    // Try raw name field first, then resolved client ID
    final name = data[nameKey]?.toString();
    if (name != null && name.isNotEmpty && !_isUuidFormat(name)) return name;

    final clientName = data[clientIdKey]?.toString();
    if (clientName != null && clientName.isNotEmpty) return clientName;

    return 'N/A';
  }

  /// Resolves an advocate name from case data.
  String _resolveCaseAdvocateName(
    Map<String, dynamic> data, {
    required String nameKey,
    required String advocateIdKey,
  }) {
    final name = data[nameKey]?.toString();
    if (name != null && name.isNotEmpty && !_isUuidFormat(name)) return name;

    final advocateName = data[advocateIdKey]?.toString();
    if (advocateName != null && advocateName.isNotEmpty) return advocateName;

    return 'N/A';
  }

  /// Checks if a string looks like a UUID.
  bool _isUuidFormat(String value) {
    final uuidRegex = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      caseSensitive: false,
    );
    return uuidRegex.hasMatch(value);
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

  /// Extracts year from a date value
  String _extractYear(dynamic value) {
    if (value == null) return '';

    // Handle DateTime object
    if (value is DateTime) {
      return value.year.toString();
    }

    // Handle Unix timestamp in milliseconds (int)
    if (value is int) {
      final dateTime = DateTime.fromMillisecondsSinceEpoch(value);
      return dateTime.year.toString();
    }

    // Handle Unix timestamp in milliseconds (double)
    if (value is double) {
      final dateTime = DateTime.fromMillisecondsSinceEpoch(value.toInt());
      return dateTime.year.toString();
    }

    // Handle string values
    if (value is String) {
      // Try to parse as number first (Unix timestamp)
      final timestamp = int.tryParse(value);
      if (timestamp != null) {
        final dateTime = DateTime.fromMillisecondsSinceEpoch(timestamp);
        return dateTime.year.toString();
      }

      // Try to parse as ISO 8601 or other date string
      final parsed = DateTime.tryParse(value);
      if (parsed != null) {
        return parsed.year.toString();
      }

      // Try to parse DD/MM/YYYY format
      final match = RegExp(r'^\d{2}/\d{2}/(\d{4})$').firstMatch(value);
      if (match != null) {
        return match.group(1)!;
      }
    }

    return '';
  }

  Widget _buildCaseDetailRow(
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      '$label:',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (isChanged) ...[
                    const SizedBox(width: 4),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Icon(
                        Icons.circle,
                        size: 6,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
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

  Widget _buildCaseDetailRowWithButton(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    IconData icon,
    String label,
    String? filePath, {
    bool isChanged = false,
    String? approvalStatus,
    String? approvalType,
    bool isNewPanel = false,
  }) {
    // Determine if button should be disabled
    bool isButtonDisabled = false;
    final statusLower = approvalStatus?.toLowerCase();
    final typeLower = approvalType?.toLowerCase();

    if (filePath != null && filePath.isNotEmpty) {
      // For Approved status + Update type: disable in OLD part if file changed
      if (statusLower == 'approved' && typeLower == 'update' && !isNewPanel) {
        // We're in old panel - check if file changed
        final oldFilePath = data['final_order_judgement_file']?.toString();
        final newFilePath = oldData?['final_order_judgement_file']?.toString();
        if (oldFilePath != newFilePath) {
          isButtonDisabled = true;
        }
      }
      // For Denied status: disable in NEW part for both insert and update
      else if (statusLower == 'denied' &&
          (typeLower == 'update' || typeLower == 'insert') &&
          isNewPanel) {
        isButtonDisabled = true;
      }
    }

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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      '$label:',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (isChanged) ...[
                    const SizedBox(width: 4),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Icon(
                        Icons.circle,
                        size: 6,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: filePath != null && filePath.isNotEmpty
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: ElevatedButton.icon(
                          onPressed: isButtonDisabled
                              ? () {
                                  ToastService.show(
                                    'This file is no longer available',
                                    type: ToastType.error,
                                  );
                                }
                              : () {
                                  showDialog(
                                    context: context,
                                    builder: (dialogContext) => PdfViewerWidget(
                                      pdfUrl: filePath,
                                      title: label,
                                    ),
                                  );
                                },
                          icon: const Icon(Icons.picture_as_pdf, size: 18),
                          label: const Text('View File'),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                        ),
                      ),
                    )
                  : Text(
                      'N/A',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.7),
                        fontWeight: FontWeight.normal,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCaseFormCard(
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

  Widget _buildCasePartyCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme, {
    required String title,
    required IconData icon,
    required bool showStar,
    required String name,
    String? address,
    String? contact,
    String? advocate,
    Map<String, bool>? changedFields,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: colorScheme.tertiary, size: 18),
              const SizedBox(width: 8),
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              if (showStar) ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.star_rounded,
                  color: Colors.amber.shade700,
                  size: 20,
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.8), height: 1),
          const SizedBox(height: 12),
          _buildCaseDetailRow(
            context,
            theme,
            colorScheme,
            Icons.person_outline,
            'Name',
            name,
            isChanged: changedFields?['name'] ?? false,
          ),
          if (address != null)
            _buildCaseDetailRow(
              context,
              theme,
              colorScheme,
              Icons.location_on_outlined,
              'Address',
              address,
              isChanged: changedFields?['address'] ?? false,
            ),
          if (contact != null)
            _buildCaseDetailRow(
              context,
              theme,
              colorScheme,
              Icons.phone_outlined,
              'Contact Number',
              contact,
              isChanged: changedFields?['contact'] ?? false,
            ),
          if (advocate != null)
            _buildCaseDetailRow(
              context,
              theme,
              colorScheme,
              Icons.gavel_outlined,
              'Advocate Name',
              advocate,
              isChanged: changedFields?['advocate'] ?? false,
            ),
        ],
      ),
    );
  }

  Widget _buildCaseHearingHistory(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    Map<String, dynamic> data, {
    List<Map<String, dynamic>>? oldHearings,
  }) {
    // Hearing dates may be embedded as a JSON array in the data
    // or stored as a string field. We'll try to parse them.
    List<Map<String, dynamic>> hearings = [];

    // Try to get hearing dates from embedded data.
    // Approval flow stores hearings under 'hearings' key,
    // while other contexts may use 'hearing_dates'.
    final hearingData = data['hearings'] ?? data['hearing_dates'];
    if (hearingData is String) {
      try {
        final decoded = jsonDecode(hearingData);
        if (decoded is List) {
          hearings = decoded.whereType<Map<String, dynamic>>().toList();
        }
      } catch (_) {}
    } else if (hearingData is List) {
      hearings = hearingData.whereType<Map<String, dynamic>>().toList();
    }

    // Helper to check if a hearing field has changed
    bool isHearingChanged(int index, String field) {
      if (oldHearings == null || index >= oldHearings.length) return false;
      final newValue = hearings[index][field]?.toString();
      final oldValue = oldHearings[index][field]?.toString();
      return newValue != oldValue;
    }

    // Helper to format date properly

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.timeline_rounded,
                color: colorScheme.tertiary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                'Hearing History',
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
          if (hearings.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.event_busy_outlined,
                      size: 48,
                      color: colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.5,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'No hearing dates recorded',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              children: hearings.asMap().entries.map((entry) {
                final index = entry.key;
                final hearing = entry.value;
                final isLast = index == hearings.length - 1;

                // Extract and format date
                final dateRaw = hearing['date'];
                String dateStr = 'N/A';

                if (dateRaw is DateTime) {
                  // DateTime object
                  dateStr =
                      '${dateRaw.day.toString().padLeft(2, '0')}/${dateRaw.month.toString().padLeft(2, '0')}/${dateRaw.year}';
                } else if (dateRaw is int) {
                  // Unix timestamp in milliseconds
                  final dateTime = DateTime.fromMillisecondsSinceEpoch(dateRaw);
                  dateStr =
                      '${dateTime.day.toString().padLeft(2, '0')}/${dateTime.month.toString().padLeft(2, '0')}/${dateTime.year}';
                } else if (dateRaw is double) {
                  // Unix timestamp in milliseconds (as double)
                  final dateTime = DateTime.fromMillisecondsSinceEpoch(
                    dateRaw.toInt(),
                  );
                  dateStr =
                      '${dateTime.day.toString().padLeft(2, '0')}/${dateTime.month.toString().padLeft(2, '0')}/${dateTime.year}';
                } else if (dateRaw is String && dateRaw.isNotEmpty) {
                  // Try to parse as number first (Unix timestamp)
                  final timestamp = int.tryParse(dateRaw);
                  if (timestamp != null) {
                    final dateTime = DateTime.fromMillisecondsSinceEpoch(
                      timestamp,
                    );
                    dateStr =
                        '${dateTime.day.toString().padLeft(2, '0')}/${dateTime.month.toString().padLeft(2, '0')}/${dateTime.year}';
                  } else {
                    // Try to parse as ISO 8601 or other date string
                    final parsed = DateTime.tryParse(dateRaw);
                    if (parsed != null) {
                      dateStr =
                          '${parsed.day.toString().padLeft(2, '0')}/${parsed.month.toString().padLeft(2, '0')}/${parsed.year}';
                    } else if (RegExp(
                      r'^\d{2}/\d{2}/\d{4}$',
                    ).hasMatch(dateRaw)) {
                      // Already in DD/MM/YYYY format
                      dateStr = dateRaw;
                    } else {
                      dateStr = dateRaw;
                    }
                  }
                }

                final summary = hearing['summary']?.toString();
                final mode = hearing['hearing_mode']?.toString();
                final status = hearing['status']?.toString();

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Timeline column
                    SizedBox(
                      width: 40,
                      child: Column(
                        children: [
                          // Timeline dot
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: colorScheme.primary,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colorScheme.onPrimary,
                                width: 2,
                              ),
                            ),
                          ),
                          // Timeline line (except for last item)
                          if (!isLast)
                            Container(
                              width: 2,
                              height: 60,
                              color: colorScheme.outline.withValues(alpha: 0.3),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    // Content column
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(bottom: isLast ? 0 : 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Date and status row
                            Container(
                              padding: isHearingChanged(index, 'date')
                                  ? const EdgeInsets.all(8)
                                  : null,
                              decoration: isHearingChanged(index, 'date')
                                  ? BoxDecoration(
                                      color: colorScheme.primaryContainer
                                          .withValues(alpha: 0.3),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: colorScheme.primary.withValues(
                                          alpha: 0.3,
                                        ),
                                      ),
                                    )
                                  : null,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.event_rounded,
                                    size: 16,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    dateStr.isNotEmpty ? dateStr : 'N/A',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight:
                                          isHearingChanged(index, 'date')
                                          ? FontWeight.w600
                                          : FontWeight.w700,
                                      color: colorScheme.onSurface,
                                    ),
                                  ),
                                  if (isHearingChanged(index, 'date')) ...[
                                    const SizedBox(width: 4),
                                    Icon(
                                      Icons.circle,
                                      size: 6,
                                      color: colorScheme.primary,
                                    ),
                                  ],
                                  if (status != null) ...[
                                    const SizedBox(width: 12),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color:
                                            status.toLowerCase() == 'completed'
                                            ? colorScheme.primary.withValues(
                                                alpha: 0.1,
                                              )
                                            : status.toLowerCase() == 'pending'
                                            ? colorScheme.tertiary.withValues(
                                                alpha: 0.1,
                                              )
                                            : colorScheme
                                                  .surfaceContainerHighest,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color:
                                              status.toLowerCase() ==
                                                  'completed'
                                              ? colorScheme.primary.withValues(
                                                  alpha: 0.3,
                                                )
                                              : status.toLowerCase() ==
                                                    'pending'
                                              ? colorScheme.tertiary.withValues(
                                                  alpha: 0.3,
                                                )
                                              : colorScheme.outline.withValues(
                                                  alpha: 0.3,
                                                ),
                                        ),
                                      ),
                                      child: Text(
                                        status,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color:
                                                  status.toLowerCase() ==
                                                      'completed'
                                                  ? colorScheme.primary
                                                  : status.toLowerCase() ==
                                                        'pending'
                                                  ? colorScheme.tertiary
                                                  : colorScheme
                                                        .onSurfaceVariant,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            // Hearing mode badge
                            if (mode != null) ...[
                              Container(
                                padding: isHearingChanged(index, 'hearing_mode')
                                    ? const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      )
                                    : null,
                                decoration:
                                    isHearingChanged(index, 'hearing_mode')
                                    ? BoxDecoration(
                                        color: colorScheme.primaryContainer
                                            .withValues(alpha: 0.3),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                      )
                                    : null,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      mode,
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: colorScheme.secondary,
                                            fontWeight:
                                                isHearingChanged(
                                                  index,
                                                  'hearing_mode',
                                                )
                                                ? FontWeight.w600
                                                : FontWeight.w600,
                                          ),
                                    ),
                                    if (isHearingChanged(
                                      index,
                                      'hearing_mode',
                                    )) ...[
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.circle,
                                        size: 6,
                                        color: colorScheme.primary,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 6),
                            ],
                            // Summary
                            if (summary != null && summary.isNotEmpty)
                              Container(
                                padding: isHearingChanged(index, 'summary')
                                    ? const EdgeInsets.all(8)
                                    : null,
                                decoration: isHearingChanged(index, 'summary')
                                    ? BoxDecoration(
                                        color: colorScheme.primaryContainer
                                            .withValues(alpha: 0.3),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.3,
                                          ),
                                        ),
                                      )
                                    : null,
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        summary,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: colorScheme.onSurface
                                                  .withValues(alpha: 0.7),
                                              fontWeight:
                                                  isHearingChanged(
                                                    index,
                                                    'summary',
                                                  )
                                                  ? FontWeight.w600
                                                  : FontWeight.normal,
                                              height: 1.5,
                                            ),
                                      ),
                                    ),
                                    if (isHearingChanged(index, 'summary')) ...[
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.circle,
                                        size: 6,
                                        color: colorScheme.primary,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}
