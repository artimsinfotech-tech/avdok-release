import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';

import '../../../database/database.dart';

class AdvocateLog extends StatefulWidget {
  final String caseId;
  final bool isApplicant;

  const AdvocateLog({
    super.key,
    required this.caseId,
    required this.isApplicant,
  });

  @override
  State<AdvocateLog> createState() => _AdvocateLogState();
}

class _AdvocateLogState extends State<AdvocateLog> {
  List<Map<String, dynamic>> _logs = [];
  bool _isLoading = true;
  Map<String, String> _userNames = {};

  @override
  void initState() {
    super.initState();
    _fetchLogs();
  }

  Future<void> _fetchLogs() async {
    try {
      final db = AppDatabase.instance;

      // Fetch case to get logs
      final caseItem = await (db.select(
        db.cases,
      )..where((t) => t.id.equals(widget.caseId))).getSingle();

      final logsJson = widget.isApplicant
          ? caseItem.applicantAdvocateLogs
          : caseItem.respondentAdvocateLogs;

      final List<dynamic> rawLogs = logsJson != null && logsJson.isNotEmpty
          ? jsonDecode(logsJson) as List
          : [];

      final parsedLogs = rawLogs.map((e) => e as Map<String, dynamic>).toList();

      // Sort logs by date descending
      parsedLogs.sort((a, b) {
        final dateA =
            DateTime.tryParse(a['date'] ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final dateB =
            DateTime.tryParse(b['date'] ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return dateB.compareTo(dateA);
      });

      // Fetch user names for advocate IDs
      final userIds = parsedLogs
          .map((l) => l['advocate']?.toString())
          .where((id) => id != null && id.length == 36) // Simple UUID check
          .toSet();

      if (userIds.isNotEmpty) {
        final users = await (db.select(
          db.appUsers,
        )..where((u) => u.id.isIn(userIds.cast<String>()))).get();
        _userNames = {for (var u in users) u.id: u.name ?? 'Unknown'};
      }

      if (mounted) {
        setState(() {
          _logs = parsedLogs;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  DateTime _toIST(DateTime utc) {
    return utc.add(const Duration(hours: 5, minutes: 30));
  }

  Widget _buildTimeWidget(String timestamp, ThemeData theme) {
    try {
      final dt = _toIST(DateTime.parse(timestamp));
      final months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      final month = months[dt.month - 1];
      final day = dt.day.toString().padLeft(2, '0');

      final hour = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
      final min = dt.minute.toString().padLeft(2, '0');
      final period = dt.hour >= 12 ? 'PM' : 'AM';

      return Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            '$hour:$min $period',
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.onSurface,
            ),
          ),
          Text(
            '$day $month',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    } catch (e) {
      return Text(
        timestamp,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
        textAlign: TextAlign.right,
      );
    }
  }

  String _getAdvocateDisplayName(dynamic advocate) {
    if (advocate == null) return 'No Advocate';
    final advStr = advocate.toString();
    if (_userNames.containsKey(advStr)) {
      return _userNames[advStr]!;
    }
    return advStr;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isCompact = AppBreakpoints.isCompact(context);

    return SafeArea(
      child: Container(
        width: isCompact ? double.infinity : 500,
        constraints: BoxConstraints(
          maxWidth: isCompact ? double.infinity : 500,
        ),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: !isCompact
              ? const BorderRadius.only(
                  topLeft: Radius.circular(12),
                  bottomLeft: Radius.circular(12),
                )
              : const BorderRadius.only(
                  topLeft: Radius.circular(12),
                  topRight: Radius.circular(12),
                ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: colorScheme.outline.withValues(alpha: 0.6),
                  ),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.person_search_rounded,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Advocate History',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            widget.isApplicant
                                ? 'Applicant Side'
                                : 'Respondent Side',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),

            // Timeline List
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _logs.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.history_rounded,
                            size: 48,
                            color: colorScheme.onSurfaceVariant.withValues(
                              alpha: 0.5,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No history found',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16.0),
                      itemCount: _logs.length,
                      itemBuilder: (context, index) {
                        final log = _logs[index];
                        final isLast = index == _logs.length - 1;
                        final color = colorScheme.primary;

                        return IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Left Column: Time & Date
                              Container(
                                width: 80,
                                padding: const EdgeInsets.only(
                                  top: 4.0,
                                  right: 12.0,
                                ),
                                child: _buildTimeWidget(
                                  log['date']?.toString() ?? '',
                                  theme,
                                ),
                              ),

                              // Middle Column: Timeline Graphic
                              Column(
                                children: [
                                  Container(
                                    width: 20,
                                    height: 20,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: color.withValues(alpha: 0.15),
                                      border: Border.all(
                                        color: color,
                                        width: 2,
                                      ),
                                    ),
                                    child: Center(
                                      child: Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: color,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (!isLast)
                                    Expanded(
                                      child: Container(
                                        width: 2,
                                        color: colorScheme.outline.withValues(
                                          alpha: 0.5,
                                        ),
                                      ),
                                    ),
                                ],
                              ),

                              // Right Column: Advocate Name
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    left: 16.0,
                                    right: 8.0,
                                    bottom: 24.0,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: colorScheme.surfaceContainerLow,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: colorScheme.outline.withValues(
                                          alpha: 0.8,
                                        ),
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Advocate Name',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 9,
                                              ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          _getAdvocateDisplayName(
                                            log['advocate'],
                                          ),
                                          style: theme.textTheme.bodyLarge
                                              ?.copyWith(
                                                color: colorScheme.onSurface,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
