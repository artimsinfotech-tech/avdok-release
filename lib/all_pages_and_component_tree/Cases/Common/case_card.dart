import 'package:material_ui/material_ui.dart';

import 'no_next_date_tag.dart';

class CaseCard extends StatelessWidget {
  final String? court;
  final String? highCourt;
  final String? bench;
  final String? tribunal;
  final String? subBench;
  final String? tribunalLocation;
  final String? applicantName;
  final String? respondentName;
  final String? courtProceeding;
  final String? caseType;
  final String? courtComplex;
  final String? courtNumber;
  final String? advocateName;
  final String? caseNumber;
  final String? diaryNo;
  final String clientName;
  final DateTime? hearingDate;
  final String status;
  final bool isSelected;

  const CaseCard({
    super.key,
    this.court,
    this.highCourt,
    this.bench,
    this.tribunal,
    this.subBench,
    this.tribunalLocation,
    this.applicantName,
    this.respondentName,
    this.courtProceeding,
    this.caseType,
    this.courtComplex,
    this.courtNumber,
    this.advocateName,
    this.caseNumber,
    this.diaryNo,
    required this.clientName,
    this.hearingDate,
    required this.status,
    this.isSelected = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    Color statusColor;
    if (status.toLowerCase().contains('hearing')) {
      statusColor = Colors.orange;
    } else if (status.toLowerCase().contains('closed')) {
      statusColor = Colors.green;
    } else {
      statusColor = colorScheme.primary;
    }

    final isClosed = status.toLowerCase().contains('closed');
    final today = DateTime.now();
    final needsNextDate =
        !isClosed &&
        (hearingDate == null ||
            DateTime(
              hearingDate!.year,
              hearingDate!.month,
              hearingDate!.day,
            ).isBefore(DateTime(today.year, today.month, today.day)));

    // A tag is drawn only when it has text, so an empty value never leaves
    // an empty box behind.
    final caseNumberText = (caseNumber ?? '').trim();
    final diaryNoText = (diaryNo ?? '').trim();

    Widget tag(String text, MaterialColor color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: textTheme.labelSmall?.copyWith(
          color: color.shade700,
          fontWeight: FontWeight.bold,
        ),
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelected
              ? colorScheme.tertiary
              : colorScheme.outline.withValues(alpha: 1),
          width: isSelected ? 2 : 1,
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (caseNumberText.isNotEmpty)
                        tag(caseNumberText, Colors.blue),
                      if (diaryNoText.isNotEmpty)
                        tag('Diary No: $diaryNoText', Colors.teal),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  status,
                  style: textTheme.labelSmall?.copyWith(
                    color: statusColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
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
                      applicantName ?? 'N/A',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (courtProceeding == 'Applicant') ...[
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
                      respondentName ?? 'N/A',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (courtProceeding == 'Respondent') ...[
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
          if (court != null && court!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.account_balance_rounded,
              label: 'Court',
              value: court!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (highCourt != null && highCourt!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.account_balance_outlined,
              label: 'High Court',
              value: highCourt!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (tribunal != null && tribunal!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.gavel_rounded,
              label: 'Tribunal',
              value: tribunal!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (tribunalLocation != null && tribunalLocation!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.location_on_outlined,
              label: 'Location',
              value: tribunalLocation!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (bench != null && bench!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.account_balance_outlined,
              label: 'Bench',
              value: bench!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (subBench != null && subBench!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.domain_outlined,
              label: 'District Commission',
              value: subBench!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (courtComplex != null && courtComplex!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.business_outlined,
              label: 'Court Complex',
              value: (courtNumber != null && courtNumber!.trim().isNotEmpty)
                  ? '${courtComplex!.trim()} (${courtNumber!.trim()})'
                  : courtComplex!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            )
          else if (courtNumber != null && courtNumber!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.meeting_room_outlined,
              label: 'Court Number',
              value: courtNumber!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),

          if (caseType != null && caseType!.trim().isNotEmpty)
            _buildInfoRow(
              icon: Icons.gavel_outlined,
              label: 'Case Type',
              value: caseType!.trim(),
              colorScheme: colorScheme,
              textTheme: textTheme,
            ),
          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.8)),
          const SizedBox(height: 8),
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
                              'Advocate : ${advocateName ?? 'Not assigned'}',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.7,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (!status.toLowerCase().contains('closed') &&
                            hearingDate != null) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Icon(
                                Icons.calendar_today_outlined,
                                size: 16,
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _getHearingDateLabel(hearingDate!),
                                style: textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.7,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '${hearingDate!.day.toString().padLeft(2, '0')}/${hearingDate!.month.toString().padLeft(2, '0')}/${hearingDate!.year}',
                                style: textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.7,
                                  ),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (needsNextDate) ...[
                          const SizedBox(height: 8),
                          const NoNextDateTag(),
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
                            'Advocate : ${advocateName ?? 'Not assigned'}',
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                        ),
                        if (!status.toLowerCase().contains('closed')) ...[
                          const SizedBox(width: 16),
                          if (hearingDate != null) ...[
                            Icon(
                              Icons.calendar_today_outlined,
                              size: 16,
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _getHearingDateLabel(hearingDate!),
                              style: textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.7,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${hearingDate!.day.toString().padLeft(2, '0')}/${hearingDate!.month.toString().padLeft(2, '0')}/${hearingDate!.year}',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.7,
                                ),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          if (needsNextDate) ...[
                            if (hearingDate != null) const SizedBox(width: 10),
                            const NoNextDateTag(),
                          ],
                        ],
                      ],
                    );
            },
          ),
        ],
      ),
    );
  }

  String _getHearingDateLabel(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final hearingDateOnly = DateTime(date.year, date.month, date.day);

    // If the hearing date is before today, it's the last hearing
    // Otherwise, it's the next hearing
    return hearingDateOnly.isBefore(today)
        ? 'Last Hearing Date:'
        : 'Next Hearing Date:';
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
