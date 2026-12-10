import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import '../../../database/database.dart';

class AssignedTaskLog extends StatefulWidget {
  final String assignedTaskId;

  const AssignedTaskLog({super.key, required this.assignedTaskId});

  @override
  State<AssignedTaskLog> createState() => _AssignedTaskLogState();
}

class _AssignedTaskLogState extends State<AssignedTaskLog> {
  List<Map<String, dynamic>> _logs = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _fetchLogs();
  }

  Future<void> _fetchLogs() async {
    try {
      final db = AppDatabase.instance;
      final assignedTask = await (db.select(
        db.assignedTasks,
      )..where((t) => t.id.equals(widget.assignedTaskId))).getSingle();

      final existingLogsRaw = assignedTask.logs;
      final List<dynamic> existingLogs = existingLogsRaw != null
          ? jsonDecode(existingLogsRaw) as List
          : [];

      final parsedLogs = existingLogs.map((e) {
        final log = e as Map<String, dynamic>;
        return log;
      }).toList();

      // sort logs by action date descending
      parsedLogs.sort((a, b) {
        final dateA =
            DateTime.tryParse(a['log_action_date'] ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final dateB =
            DateTime.tryParse(b['log_action_date'] ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
        return dateB.compareTo(dateA);
      });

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

  Color _getLevelColor(String status, ColorScheme colorScheme) {
    switch (status.toLowerCase()) {
      case 'redo':
        return colorScheme.error;
      case 'submitted':
        return Colors.green.shade700;
      case 'in_progress':
        return Colors.blue.shade700;
      case 'pending':
      default:
        return colorScheme.primary;
    }
  }

  IconData _getLevelIcon(String status) {
    switch (status.toLowerCase()) {
      case 'redo':
        return Icons.replay_rounded;
      case 'submitted':
        return Icons.check_circle_rounded;
      case 'in_progress':
        return Icons.timelapse_rounded;
      case 'pending':
      default:
        return Icons.hourglass_top_rounded;
    }
  }

  DateTime _toIST(DateTime utc) {
    return utc.add(const Duration(hours: 5, minutes: 30));
  }

  String _formatTimestamp(String timestamp) {
    if (timestamp.isEmpty) return 'N/A';
    try {
      final dt = _toIST(DateTime.parse(timestamp));
      return DateFormat('dd MMM yyyy, hh:mm a').format(dt);
    } catch (e) {
      return timestamp;
    }
  }

  Widget _buildStatusBadge(String status, Color color, ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        status.toUpperCase(),
        style: theme.textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.0,
        ),
      ),
    );
  }

  Widget _buildDetailRow(
    String label,
    String value,
    IconData icon,
    ThemeData theme,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              icon,
              size: 14,
              color: theme.colorScheme.primary.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label.replaceAll('_', ' '),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                    fontSize: 9,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurface,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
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
                          Icons.history_rounded,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Task Logs',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Assignment History',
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
                            'No logs found',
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
                        final status = log['status']?.toString() ?? 'pending';
                        final isRedo = log['redo'] == true;
                        final displayStatus = isRedo ? 'redo' : status;

                        final levelColor = _getLevelColor(
                          displayStatus,
                          colorScheme,
                        );
                        final isLast = index == _logs.length - 1;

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
                                  log['log_action_date']?.toString() ?? '',
                                  theme,
                                ),
                              ),

                              // Middle Column: Timeline Graphic (Line & Dot)
                              Column(
                                children: [
                                  Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: levelColor.withValues(alpha: 0.15),
                                      border: Border.all(
                                        color: levelColor,
                                        width: 2,
                                      ),
                                    ),
                                    child: Center(
                                      child: Icon(
                                        _getLevelIcon(displayStatus),
                                        size: 14,
                                        color: levelColor,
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

                              // Right Column: Message & Badges (Detailed Card)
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
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Row(
                                              children: [
                                                _buildStatusBadge(
                                                  displayStatus,
                                                  levelColor,
                                                  theme,
                                                ),
                                                if (log['new_submission_date'] !=
                                                    null) ...[
                                                  const SizedBox(width: 8),
                                                  _buildStatusBadge(
                                                    'Rescheduled',
                                                    Colors.orange,
                                                    theme,
                                                  ),
                                                ],
                                              ],
                                            ),
                                            if (isRedo)
                                              Icon(
                                                Icons.warning_amber_rounded,
                                                size: 16,
                                                color: colorScheme.error,
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 16),

                                        // Redo Reason
                                        if (log['redo_reason'] != null)
                                          _buildDetailRow(
                                            'Redo Reason',
                                            log['redo_reason'].toString(),
                                            Icons.info_outline,
                                            theme,
                                          ),

                                        // Submission Message
                                        if (log['submission_message'] != null)
                                          _buildDetailRow(
                                            'Submission Message',
                                            log['submission_message']
                                                .toString(),
                                            Icons.message_outlined,
                                            theme,
                                          ),

                                        // Dates
                                        if (log['expected_submission_date'] !=
                                            null)
                                          _buildDetailRow(
                                            log['new_submission_date'] != null
                                                ? 'Old Submission Date'
                                                : 'Expected Submission Date',
                                            _formatTimestamp(
                                              log['expected_submission_date']
                                                  .toString(),
                                            ),
                                            Icons.event_note_outlined,
                                            theme,
                                          ),
                                        if (log['new_submission_date'] != null)
                                          _buildDetailRow(
                                            'New Submission Date',
                                            _formatTimestamp(
                                              log['new_submission_date']
                                                  .toString(),
                                            ),
                                            Icons.calendar_today_outlined,
                                            theme,
                                          ),
                                        if (log['actual_submission_date'] !=
                                                null ||
                                            log['actual_submitted_date'] !=
                                                null)
                                          _buildDetailRow(
                                            'Submission Date',
                                            _formatTimestamp(
                                              (log['actual_submission_date'] ??
                                                      log['actual_submitted_date'])
                                                  .toString(),
                                            ),
                                            Icons.event_available_outlined,
                                            theme,
                                          ),

                                        // Catch-all for any other dynamic fields in the log
                                        ...log.entries
                                            .where((e) {
                                              final key = e.key.toLowerCase();
                                              return ![
                                                'status',
                                                'pending',
                                                'redo',
                                                'redo_reason',
                                                'submission_message',
                                                'new_submission_date',
                                                'expected_submission_date',
                                                'actual_submission_date',
                                                'actual_submitted_date',
                                                'log_action_date',
                                                'message',
                                              ].contains(key);
                                            })
                                            .map((e) {
                                              final value = e.value.toString();
                                              final displayValue =
                                                  e.key.toLowerCase().contains(
                                                    'date',
                                                  )
                                                  ? _formatTimestamp(value)
                                                  : value;
                                              return _buildDetailRow(
                                                e.key,
                                                displayValue,
                                                Icons.more_horiz,
                                                theme,
                                              );
                                            }),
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
