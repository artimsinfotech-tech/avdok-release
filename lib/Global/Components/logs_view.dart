import 'package:avdok/database/database.dart';
import 'package:drift/drift.dart'
    show BooleanExpressionOperators, StringExpressionOperators;
import 'package:avdok/services/e2ee/e2ee_sync.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../services/globals.dart';

class LogsView extends StatefulWidget {
  final String title;
  final String rowId;
  final VoidCallback? onClose;

  const LogsView({
    super.key,
    required this.title,
    required this.rowId,
    this.onClose,
  });

  @override
  State<LogsView> createState() => _LogsViewState();
}

class _LogsViewState extends State<LogsView> {
  List<Map<String, dynamic>> _logs = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _fetchLogs();
  }

  Future<void> _fetchLogs() async {
    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) {
        if (mounted) {
          setState(() {
            _isLoading = false;
          });
        }
        return;
      }

      // 1. Fetch user map for names
      final usersResponse = await Supabase.instance.client
          .from('users')
          .select('id, name')
          .eq('firm_id', firmId);

      final userMap = <String, String>{};
      for (var u in (usersResponse as List<dynamic>)) {
        userMap[u['id'].toString()] = u['name']?.toString() ?? 'Unknown';
      }

      // 2. Fetch global approvals related to this rowId. In an encrypted
      // firm new_data is only readable on the device, so the approvals are
      // read from the local copy (global_approval is synced whole).
      final List<dynamic> gaResponse;
      if (E2eeSync.encryptWrites) {
        final db = AppDatabase.instance;
        final local =
            await (db.select(db.globalApprovals)..where(
                  (t) =>
                      t.updateOrDeleteRowId.equals(widget.rowId) |
                      t.newData.contains(widget.rowId),
                ))
                .get();
        // Same shape as the Supabase rows the code below reads.
        gaResponse = [
          for (final g in local)
            {
              'id': g.id,
              'status': g.status,
              'action_by': g.actionBy,
              'approved_by': g.approvedBy,
              'approved_date': g.approvedDate?.toUtc().toIso8601String(),
              'denied_by': g.deniedBy,
              'denied_date': g.deniedDate?.toUtc().toIso8601String(),
              'denied_reason': g.deniedReason,
              'new_data': g.newData,
              'update_or_delete_row_id': g.updateOrDeleteRowId,
            },
        ];
      } else {
        gaResponse = await Supabase.instance.client
            .from('global_approval')
            .select()
            .or(
              'update_or_delete_row_id.eq.${widget.rowId},new_data.ilike.%${widget.rowId}%',
            );
      }

      final List<String> relatedIds = [widget.rowId];
      final Map<String, dynamic> gaMap = {};

      for (var ga in gaResponse) {
        final id = ga['id'].toString();
        relatedIds.add(id);
        gaMap[id] = ga;
      }

      // 3. Fetch logs
      final response = await E2eeSync.decryptAll(
        'logs',
        (await Supabase.instance.client
            .from('logs')
            .select()
            .eq('firm_id', firmId)
            .inFilter('row_id', relatedIds)
            .order('created_at', ascending: false)),
      );

      if (mounted) {
        setState(() {
          _logs = (response as List<dynamic>)
              .where((log) {
                final tableName = log['table_name']?.toString();
                final action = log['action']?.toString();
                // Redundant global_approval logs for "Approve Request" are skipped
                // because the target table action log is more descriptive.
                if (tableName == 'global_approval' &&
                    action == 'Approve Request') {
                  return false;
                }
                return true;
              })
              .map((log) {
                final status = log['status']?.toString() ?? 'INFO';
                final action = log['action']?.toString() ?? '';
                final description = log['description']?.toString();
                final logUserId = log['user_id']?.toString();
                final rowId = log['row_id']?.toString();
                final tableName = log['table_name']?.toString();

                String message = description ?? action;
                String level = 'INFO';

                if (status.toUpperCase() == 'FAILED' ||
                    status.toUpperCase() == 'ERROR') {
                  level = 'ERROR';
                } else if (status.toUpperCase() == 'WARNING') {
                  level = 'WARNING';
                }

                if (tableName == 'global_approval') {
                  final ga = gaMap[rowId];
                  if (ga != null) {
                    String appended = '';
                    if (action == 'Approve Request' ||
                        action == 'Deny Request') {
                      final isApproved = action == 'Approve Request';
                      final authorId = isApproved
                          ? ga['approved_by']?.toString()
                          : ga['denied_by']?.toString();
                      final dateStr = isApproved
                          ? ga['approved_date']?.toString()
                          : ga['denied_date']?.toString();
                      final actionBy = ga['action_by']?.toString();
                      final label = isApproved ? 'Approved by' : 'Denied by';
                      final dateLabel = isApproved
                          ? 'Approved at'
                          : 'Denied at';

                      if (authorId != null && userMap.containsKey(authorId)) {
                        appended += '\n$label: ${userMap[authorId]}';
                      }

                      if (dateStr != null) {
                        try {
                          final dt = _toIST(DateTime.parse(dateStr));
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
                          final hour = dt.hour == 0
                              ? 12
                              : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
                          final min = dt.minute.toString().padLeft(2, '0');
                          final period = dt.hour >= 12 ? 'PM' : 'AM';
                          appended +=
                              '\n$dateLabel: $day $month $hour:$min $period';
                        } catch (_) {
                          appended += '\n$dateLabel: $dateStr';
                        }
                      }

                      if (actionBy != null && userMap.containsKey(actionBy)) {
                        appended +=
                            '\nRequest created by: ${userMap[actionBy]}';
                      }

                      if (!isApproved && ga['denied_reason'] != null) {
                        appended += '\nReason: ${ga['denied_reason']}';
                      }
                    } else {
                      if (logUserId != null && userMap.containsKey(logUserId)) {
                        if (action.toUpperCase() == 'INSERT' ||
                            action.toUpperCase() == 'CREATE') {
                          appended +=
                              '\nRequest created by: ${userMap[logUserId]}';
                        } else if (action.toUpperCase() == 'UPDATE') {
                          appended +=
                              '\nRequest updated by: ${userMap[logUserId]}';
                        } else if (action.toUpperCase() == 'DELETE') {
                          appended +=
                              '\nRequest deleted by: ${userMap[logUserId]}';
                        } else {
                          appended += '\nAction by: ${userMap[logUserId]}';
                        }
                      }
                    }
                    message += appended;
                  }
                } else if (action.toUpperCase().startsWith('APPROVE') &&
                    action.toUpperCase() != 'APPROVE REQUEST') {
                  // Robust logic to find the corresponding approval record
                  final relatedGas = gaMap.values.where((ga) {
                    final status = ga['status']?.toString().toLowerCase();
                    if (status != 'approved') return false;

                    final gaRowId = ga['update_or_delete_row_id']?.toString();
                    if (gaRowId != null && gaRowId == rowId) return true;

                    final newData = ga['new_data']?.toString() ?? '';
                    if (rowId != null && newData.contains(rowId)) return true;

                    return false;
                  }).toList();

                  if (relatedGas.isNotEmpty) {
                    relatedGas.sort(
                      (a, b) => (b['approved_date']?.toString() ?? '')
                          .compareTo(a['approved_date']?.toString() ?? ''),
                    );
                    final ga = relatedGas.first;
                    final approvedBy = ga['approved_by']?.toString();
                    final actionBy = ga['action_by']?.toString();
                    final approvedDate = ga['approved_date']?.toString();

                    if (approvedBy != null && userMap.containsKey(approvedBy)) {
                      message += '\nApproved by: ${userMap[approvedBy]}';
                    }
                    if (approvedDate != null) {
                      try {
                        final dt = _toIST(DateTime.parse(approvedDate));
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
                        final hour = dt.hour == 0
                            ? 12
                            : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
                        final min = dt.minute.toString().padLeft(2, '0');
                        final period = dt.hour >= 12 ? 'PM' : 'AM';
                        message +=
                            '\nApproved at: $day $month $hour:$min $period';
                      } catch (_) {
                        message += '\nApproved at: $approvedDate';
                      }
                    }
                    if (actionBy != null && userMap.containsKey(actionBy)) {
                      message += '\nRequest created by: ${userMap[actionBy]}';
                    }
                  } else if (logUserId != null &&
                      userMap.containsKey(logUserId)) {
                    message += '\nApproved by: ${userMap[logUserId]}';
                  }
                } else if (logUserId != null &&
                    userMap.containsKey(logUserId)) {
                  if (action.toUpperCase() == 'INSERT' ||
                      action.toUpperCase() == 'CREATE') {
                    message += '\nCreated by: ${userMap[logUserId]}';
                  } else if (action.toUpperCase() == 'UPDATE') {
                    message += '\nUpdated by: ${userMap[logUserId]}';
                  } else if (action.toUpperCase() == 'DELETE') {
                    message += '\nDeleted by: ${userMap[logUserId]}';
                  } else {
                    message += '\nAction by: ${userMap[logUserId]}';
                  }
                }

                return {
                  'time': log['created_at']?.toString() ?? '',
                  'level': level,
                  'message': message.isNotEmpty
                      ? message.trim()
                      : 'Activity logged',
                };
              })
              .toList();
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Error fetching logs: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Color _getLevelColor(String level, ColorScheme colorScheme) {
    switch (level.toUpperCase()) {
      case 'ERROR':
        return colorScheme.error;
      case 'WARNING':
        return Colors.amber.shade700;
      case 'INFO':
      default:
        return colorScheme.primary;
    }
  }

  IconData _getLevelIcon(String level) {
    switch (level.toUpperCase()) {
      case 'ERROR':
        return Icons.close;
      case 'WARNING':
        return Icons.priority_high;
      case 'INFO':
      default:
        return Icons.check;
    }
  }

  // Convert UTC DateTime to IST (UTC+5:30)
  DateTime _toIST(DateTime utc) {
    return utc.add(const Duration(hours: 5, minutes: 30));
  }

  // Parses 'YYYY-MM-DD HH:MM:SS' into a nice multi-line string.
  // e.g. "03 Apr\n10:00 AM"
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

    return SafeArea(
      child: Container(
        width: (kIsWeb || (!kIsWeb && (Platform.isWindows || Platform.isMacOS)))
            ? 500
            : double.infinity,
        constraints: BoxConstraints(
          maxWidth:
              (kIsWeb || (!kIsWeb && (Platform.isWindows || Platform.isMacOS)))
              ? 500
              : double.infinity,
        ),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius:
              (kIsWeb || (!kIsWeb && (Platform.isWindows || Platform.isMacOS)))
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
                          Icons.timeline_rounded,
                          color: colorScheme.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Activity Logs',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            widget.title,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  IconButton(
                    onPressed: () {
                      if (widget.onClose != null) {
                        widget.onClose!();
                      } else {
                        Navigator.pop(context);
                      }
                    },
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
                            'No latest logs found',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16.0),
                      itemCount: _logs.length + 1,
                      itemBuilder: (context, index) {
                        // Show notice at the top
                        if (index == 0) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 16.0),
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: colorScheme.primary.withValues(
                                  alpha: 0.05,
                                ),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: colorScheme.primary.withValues(
                                    alpha: 0.2,
                                  ),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.info_outline_rounded,
                                    size: 18,
                                    color: colorScheme.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Logs are available for the last ${Globals.subscriptionDetails?.maxDaysLog ?? 30} days from current date.',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                            fontStyle: FontStyle.italic,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }

                        final log = _logs[index - 1];
                        final level = log['level'] as String;
                        final levelColor = _getLevelColor(level, colorScheme);
                        final isLast = index == _logs.length;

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
                                  log['time'] as String,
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
                                        _getLevelIcon(level),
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

                              // Right Column: Message & Badges
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    left: 16.0,
                                    right: 8.0,
                                    bottom: 24.0,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        log['message'] as String,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                              height: 1.4,
                                            ),
                                      ),
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: levelColor.withValues(
                                            alpha: 0.1,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                          border: Border.all(
                                            color: levelColor.withValues(
                                              alpha: 0.5,
                                            ),
                                          ),
                                        ),
                                        child: Text(
                                          level,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: levelColor,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 10,
                                                letterSpacing: 0.5,
                                              ),
                                        ),
                                      ),
                                    ],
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
