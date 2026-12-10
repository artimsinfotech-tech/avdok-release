import 'dart:convert';
import 'package:avdok/database/sync_to_drift_and_subscribe.dart';
import 'package:avdok/database/database.dart';
import 'package:avdok/database/local_to_cloud.dart';
import 'package:avdok/services/approval_service.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/subscription_guard.dart';
import 'package:avdok/Global/Components/confirmation_dialog.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:avdok/services/supabase_storage_service.dart';

/// Handles approval action (approve/deny) for both web and phone versions
class ApprovalActionHandler {
  /// Parses the [dataString] from approval.newData/oldData into a Map.
  /// Tries jsonDecode first; if that fails (e.g. Dart Map.toString() output),
  /// falls back to a custom parser that handles unquoted keys.
  static Map<String, dynamic> _parseApprovalData(String? dataString) {
    if (dataString == null || dataString.trim().isEmpty) return {};

    // 1. Try standard JSON decode
    try {
      final decoded = jsonDecode(dataString);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // Not valid JSON, try fallback parser below
    }

    // 2. Fallback: parse Dart Map.toString() output like {key: value, key2: value2}
    final result = <String, dynamic>{};
    final content = dataString.trim();
    if (!content.startsWith('{') || !content.endsWith('}')) return result;
    final inner = content.substring(1, content.length - 1).trim();
    if (inner.isEmpty) return result;

    // Split by commas respecting nesting depth
    final entries = <String>[];
    var depth = 0;
    var current = StringBuffer();
    for (final char in inner.split('')) {
      if (char == '{' || char == '[') depth++;
      if (char == '}' || char == ']') depth--;
      if (char == ',' && depth == 0) {
        entries.add(current.toString().trim());
        current = StringBuffer();
      } else {
        current.write(char);
      }
    }
    if (current.toString().trim().isNotEmpty) {
      entries.add(current.toString().trim());
    }

    for (final entry in entries) {
      final colonIndex = entry.indexOf(':');
      if (colonIndex < 0) continue;
      var key = entry.substring(0, colonIndex).trim();
      var value = entry.substring(colonIndex + 1).trim();

      // Strip quotes from key
      if ((key.startsWith("'") && key.endsWith("'")) ||
          (key.startsWith('"') && key.endsWith('"'))) {
        key = key.substring(1, key.length - 1);
      }

      // Strip quotes from value
      if ((value.startsWith("'") && value.endsWith("'")) ||
          (value.startsWith('"') && value.endsWith('"'))) {
        value = value.substring(1, value.length - 1);
      }

      if (value == 'null') {
        result[key] = null;
      } else {
        result[key] = value;
      }
    }

    return result;
  }

  /// Subscription-limit check for an approved "Insert" request. Shows a toast
  /// and returns false when the plan doesn't allow another record.
  static Future<bool> _withinSubscriptionLimits(
    String? tableName,
    Map<String, dynamic> data,
  ) async {
    DateTime? dateOf(String key) =>
        DateTime.tryParse(data[key]?.toString() ?? '');
    switch (tableName) {
      case 'cases':
        return SubscriptionGuard.ensureCanAddCase();
      case 'invoice':
      case 'invoices':
        return SubscriptionGuard.ensureCanAddInvoice(
          date: dateOf('invoice_date'),
        );
      case 'expenses':
        return SubscriptionGuard.ensureCanAddExpense(date: dateOf('date'));
      default:
        return true;
    }
  }

  /// Maps a DB table name to the `route_page` value the requester should land
  /// on after their request is approved or denied.
  static String _routePageForTable(String? tableName) {
    switch (tableName) {
      case 'hearing_date':
        return 'calendar_hearings';
      case 'cases':
        return 'cases';
      case 'district':
        return 'district';
      case 'court_complex':
        return 'court_complex';
      case 'leave_type':
        return 'leave_type';
      case 'services':
      case 'service':
        return 'services';
      case 'clients':
      case 'client':
        return 'clients';
      case 'expenses':
      case 'recurring_expense_header':
        return 'expenses';
      default:
        return 'notifications';
    }
  }

  /// Converts table name to display name (e.g., "leave_type" -> "Leave Type")
  static String _formatTableName(String tableName) {
    final lower = tableName.toLowerCase();
    if (lower == 'recurring_expense_header') {
      return 'Recurring Expense';
    }
    return tableName
        .replaceAll('_', ' ')
        .split(' ')
        .map(
          (word) => word.isEmpty
              ? ''
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }

  /// Resolves a notification recipient's `users.user_id` (Supabase Auth UID)
  /// from their internal `users.id` (DB primary key). Notifications are
  /// matched/delivered by `user_id`, so every `send_to` must use it.
  /// Falls back to the raw [userId] when the user isn't found locally.
  static Future<String?> _resolveRecipientUserId(String? userId) async {
    if (userId == null || userId.isEmpty) return null;
    try {
      final user = await (AppDatabase.instance.select(
        AppDatabase.instance.appUsers,
      )..where((t) => t.id.equals(userId))).getSingleOrNull();
      if (user != null && user.userId != null && user.userId!.isNotEmpty) {
        return user.userId;
      }
      return userId;
    } catch (e) {
      debugPrint(
        'ApprovalActionHandler: Failed to resolve user_id for $userId: $e',
      );
      return userId;
    }
  }

  /// Shows approve confirmation dialog based on approval type
  static Future<bool?> showApproveConfirmDialog({
    required BuildContext context,
    required String approvalType,
  }) async {
    String title;
    String message;

    if (approvalType == 'Update') {
      title = 'Approve Update Request';
      message = 'Are you sure you want to approve this update request?';
    } else if (approvalType == 'Delete') {
      title = 'Approve Delete Request';
      message = 'Are you sure you want to approve this delete request?';
    } else {
      title = 'Approve Request';
      message = 'Are you sure you want to approve this insertion request?';
    }

    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.8),
            width: 1,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            style: TextButton.styleFrom().copyWith(
              mouseCursor: WidgetStateProperty.all(SystemMouseCursors.click),
            ),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom().copyWith(
              mouseCursor: WidgetStateProperty.all(SystemMouseCursors.click),
            ),
            child: const Text('Approve'),
          ),
        ],
      ),
    );
  }

  /// Shows deny request dialog with reason field
  static Future<Map<String, dynamic>?> showDenyDialog({
    required BuildContext context,
  }) async {
    final TextEditingController reasonController = TextEditingController();
    final FocusNode focusNode = FocusNode();
    bool disposed = false;

    void disposeDialogResources() {
      if (!disposed) {
        disposed = true;
        focusNode.dispose();
        reasonController.dispose();
      }
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Deny Request'),
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: Theme.of(context).colorScheme.outline.withValues(alpha: 0.8),
            width: 1,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Please provide a reason for denying this request:'),
            const SizedBox(height: 16),
            TextField(
              selectAllOnFocus: false,
              controller: reasonController,
              focusNode: focusNode,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Reason for denial',
                hintStyle: TextStyle(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.6),
                ),
                border: OutlineInputBorder(),
              ),
              maxLines: 3,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            style: TextButton.styleFrom().copyWith(
              mouseCursor: WidgetStateProperty.all(SystemMouseCursors.click),
            ),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style:
                FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ).copyWith(
                  mouseCursor: WidgetStateProperty.all(
                    SystemMouseCursors.click,
                  ),
                ),
            child: const Text('Deny'),
          ),
        ],
      ),
    );

    // Dispose the FocusNode/controller only AFTER the dialog is fully
    // removed from the tree. Disposing immediately when showDialog resolves
    // disposes a FocusNode while the dialog's exit still has the TextField
    // attached, which crashes teardown with
    // "A FocusNode was used after being disposed" followed by
    // "_dependents.isEmpty" / dirty-build-scope red screens.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      disposeDialogResources();
    });

    if (confirmed == true) {
      final reason = reasonController.text.trim();
      if (reason.isEmpty) {
        ToastService.show('Please provide a reason', type: ToastType.error);
        disposeDialogResources();
        return null;
      }
      disposeDialogResources();
      return {'confirmed': true, 'reason': reason};
    }

    disposeDialogResources();
    return null;
  }

  /// Handles approve action for all approval types (Update, Delete, Insert)
  /// Returns true if approval was successful
  static Future<bool> handleApprove({
    required BuildContext context,
    required ApprovalWithUser approval,
    required VoidCallback onSuccess,
    required VoidCallback? onClose,
  }) async {
    final approvalType = approval.approval.approvalType;

    // Partial sync: the row an Update/Delete is about (an old case or
    // hearing) may not be on this device yet - bring it, with its parent.
    final relatedTable = approval.approval.relatedTableName;
    final relatedRowId = approval.approval.updateOrDeleteRowId;
    if (relatedTable != null &&
        relatedRowId != null &&
        relatedRowId.isNotEmpty &&
        SyncToDriftAndSubscribe.scopedTables.contains(relatedTable)) {
      final ok = await SyncOnDemand.ensureRows(relatedTable, [relatedRowId]);
      if (!ok) {
        ToastService.show(
          'Could not load this record. Check your internet connection.',
          type: ToastType.error,
        );
        return false;
      }
    }
    if (!context.mounted) return false;

    // ── Handle Update Approval ──────────────────────────────────────────────
    if (approvalType == 'Update') {
      // ── Handle hearing_date table update ────────────────────────────────
      if (approval.approval.relatedTableName == 'hearing_date') {
        final confirmed = await showApproveConfirmDialog(
          context: context,
          approvalType: approvalType ?? 'Insert',
        );

        if (confirmed == true) {
          final targetData = _parseApprovalData(approval.approval.newData);
          final rowId = approval.approval.updateOrDeleteRowId;

          if (rowId == null || rowId.isEmpty) {
            ToastService.show(
              'Update row ID is missing',
              type: ToastType.error,
            );
            return false;
          }

          // Remove last_hearing_date_id - it's not a real column in hearing_date table
          targetData.remove('last_hearing_date_id');

          // Remove case display fields - they're only for UI display, not for syncing
          targetData.remove('case_number');
          targetData.remove('court_proceeding');
          targetData.remove('applicant_name');
          targetData.remove('applicant_client_id');
          targetData.remove('respondent_name');
          targetData.remove('respondent_client_id');

          // Extract assigned_to and case_id for notification before removing display fields
          final assignedToId = targetData['assigned_to'] as String?;
          final caseIdForNotification = targetData['case_id'] as String?;
          final dateForNotification = targetData['date'];

          // Get the previous assigned_to and date values from old_data for comparison
          final oldData = _parseApprovalData(approval.approval.oldData);
          final previousAssignedToId = oldData['assigned_to'] as String?;
          final previousDateForNotification = oldData['date'];

          // Resolve notification recipients to users.user_id (Supabase Auth UID)
          final requesterUserId = await _resolveRecipientUserId(
            approval.approval.actionBy,
          );
          final assignedToUserId = await _resolveRecipientUserId(assignedToId);
          final previousAssignedToUserId = await _resolveRecipientUserId(
            previousAssignedToId,
          );

          // Remove summary if date is in the future (summary should only be for past/today dates)
          // Check if the date field exists and determine if it's in the future
          final dateValue = targetData['date'];
          if (dateValue != null) {
            DateTime? parsedDate;
            if (dateValue is String) {
              parsedDate = DateTime.tryParse(dateValue);
            } else if (dateValue is int) {
              parsedDate = DateTime.fromMillisecondsSinceEpoch(dateValue);
            }

            if (parsedDate != null) {
              final today = DateTime.now();
              final todayDate = DateTime(today.year, today.month, today.day);
              final hearingDateOnly = DateTime(
                parsedDate.year,
                parsedDate.month,
                parsedDate.day,
              );
              final isFutureDate = hearingDateOnly.isAfter(todayDate);

              // If date is in the future, remove summary from the update
              if (isFutureDate) {
                targetData.remove('summary');
              }

              // Normalize date to midnight UTC in format "2026-04-24 00:00:00+00"
              final normalizedDate = DateTime.utc(
                parsedDate.year,
                parsedDate.month,
                parsedDate.day,
              );
              targetData['date'] =
                  '${normalizedDate.toIso8601String().split('T').first} 00:00:00+00';
            }
          }

          // Convert epoch millisecond timestamps to ISO 8601 for Supabase
          _convertDateFieldsToIso8601(targetData);

          // Prepare sync operations
          final List<SyncOp> ops = [
            // 1. Update the hearing date
            SyncOp(
              tableName: 'hearing_date',
              type: SyncType.update,
              data: {'id': rowId, ...targetData},
              action: 'Approve Hearing Date Update',
              description:
                  'Approved update of hearing date: ${approval.approval.description}',
            ),
            // 2. Update approval status
            SyncOp(
              tableName: 'global_approval',
              type: SyncType.update,
              data: {
                'id': approval.approval.id,
                'status': 'Approved',
                'approved_by': Globals.userDetails?.id,
                'approved_date': DateTime.now().toIso8601String(),
              },
              action: 'Approve Request',
              description: 'Updated global_approval status to Approved',
            ),
            // 3. Notify requester
            SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              data: {
                'id': const Uuid().v4(),
                'title': 'Request Approved',
                'text': 'Your hearing date update request has been approved.',
                'send_to': [requesterUserId],
                'route_page': 'calendar_hearings',
              },
            ),
          ];

          // 4. Notify relevant parties based on changes (date change and/or assignee change)
          if (caseIdForNotification != null) {
            try {
              // Get case number and advocate IDs from database
              final caseData =
                  await (AppDatabase.instance.select(AppDatabase.instance.cases)
                        ..where((t) => t.id.equals(caseIdForNotification)))
                      .getSingleOrNull();

              if (caseData != null) {
                final caseNumber = caseData.caseNumber ?? 'N/A';
                final applicantAdvocateId = caseData.applicantAdvocateId;
                final respondentAdvocateId = caseData.respondentAdvocateId;
                final actionByUserId = approval.approval.actionBy;

                // Resolve advocate recipients to users.user_id (Supabase Auth UID)
                final applicantAdvocateUserId = await _resolveRecipientUserId(
                  applicantAdvocateId,
                );
                final respondentAdvocateUserId = await _resolveRecipientUserId(
                  respondentAdvocateId,
                );

                // Parse new date for notification message
                String newHearingDateStr = 'N/A';
                DateTime? parsedNewDate;
                if (dateForNotification != null) {
                  if (dateForNotification is String) {
                    parsedNewDate = DateTime.tryParse(dateForNotification);
                  } else if (dateForNotification is int) {
                    parsedNewDate = DateTime.fromMillisecondsSinceEpoch(
                      dateForNotification,
                    );
                  } else if (dateForNotification is DateTime) {
                    parsedNewDate = dateForNotification;
                  }

                  if (parsedNewDate != null) {
                    newHearingDateStr =
                        '${parsedNewDate.day.toString().padLeft(2, '0')}/${parsedNewDate.month.toString().padLeft(2, '0')}/${parsedNewDate.year}';
                  }
                }

                // Parse old date for notification message
                String oldHearingDateStr = 'N/A';
                if (previousDateForNotification != null) {
                  DateTime? parsedDate;
                  if (previousDateForNotification is String) {
                    parsedDate = DateTime.tryParse(previousDateForNotification);
                  } else if (previousDateForNotification is int) {
                    parsedDate = DateTime.fromMillisecondsSinceEpoch(
                      previousDateForNotification,
                    );
                  } else if (previousDateForNotification is DateTime) {
                    parsedDate = previousDateForNotification;
                  }

                  if (parsedDate != null) {
                    oldHearingDateStr =
                        '${parsedDate.day.toString().padLeft(2, '0')}/${parsedDate.month.toString().padLeft(2, '0')}/${parsedDate.year}';
                  }
                }

                // Build a calendar_hearings route with the new date when available.
                final newDateSuffix = parsedNewDate != null
                    ? ':${parsedNewDate.toIso8601String().split('T').first}'
                    : '';

                // Track notified user IDs to avoid duplicates
                final notifiedUserIds = <String>{};

                // Check if hearing date has changed
                final dateChanged =
                    dateForNotification != previousDateForNotification;

                if (dateChanged) {
                  // Send notification to applicant advocate (if not the person who made the request)
                  if (applicantAdvocateId != null &&
                      applicantAdvocateId != actionByUserId) {
                    ops.add(
                      SyncOp(
                        tableName: 'notifications',
                        type: SyncType.insert,
                        data: {
                          'id': const Uuid().v4(),
                          'title': 'Hearing Date Changed',
                          'text':
                              'The hearing date for case $caseNumber has been changed from $oldHearingDateStr to $newHearingDateStr.',
                          'send_to': [applicantAdvocateUserId],
                          'route_page': 'calendar_hearings$newDateSuffix',
                        },
                      ),
                    );
                    notifiedUserIds.add(applicantAdvocateId);
                  }

                  // Send notification to respondent advocate (if not the person who made the request)
                  if (respondentAdvocateId != null &&
                      respondentAdvocateId != actionByUserId) {
                    ops.add(
                      SyncOp(
                        tableName: 'notifications',
                        type: SyncType.insert,
                        data: {
                          'id': const Uuid().v4(),
                          'title': 'Hearing Date Changed',
                          'text':
                              'The hearing date for case $caseNumber has been changed from $oldHearingDateStr to $newHearingDateStr.',
                          'send_to': [respondentAdvocateUserId],
                          'route_page': 'calendar_hearings$newDateSuffix',
                        },
                      ),
                    );
                    notifiedUserIds.add(respondentAdvocateId);
                  }

                  // Send notification to assigned proxy advocate (if exists and not already notified)
                  if (assignedToId != null &&
                      !notifiedUserIds.contains(assignedToId)) {
                    ops.add(
                      SyncOp(
                        tableName: 'notifications',
                        type: SyncType.insert,
                        data: {
                          'id': const Uuid().v4(),
                          'title': 'Hearing Date Changed',
                          'text':
                              'The hearing date for case $caseNumber has been changed from $oldHearingDateStr to $newHearingDateStr.',
                          'send_to': [assignedToUserId],
                          'route_page': 'calendar_hearings$newDateSuffix',
                        },
                      ),
                    );
                  }
                }

                // Check if assignee has changed (only if date hasn't changed to avoid duplicate notifications)
                if (!dateChanged && previousAssignedToId != assignedToId) {
                  // Send unassignment notification to previous assignee (if existed)
                  if (previousAssignedToId != null) {
                    ops.add(
                      SyncOp(
                        tableName: 'notifications',
                        type: SyncType.insert,
                        data: {
                          'id': const Uuid().v4(),
                          'title': 'Proxy Advocate Unassigned',
                          'text':
                              'You have been unassigned as proxy advocate for hearing date of case $caseNumber on $newHearingDateStr.',
                          'send_to': [previousAssignedToUserId],
                          'route_page': 'calendar_hearings$newDateSuffix',
                        },
                      ),
                    );
                  }

                  // Send assignment notification to new assignee (if exists)
                  if (assignedToId != null) {
                    ops.add(
                      SyncOp(
                        tableName: 'notifications',
                        type: SyncType.insert,
                        data: {
                          'id': const Uuid().v4(),
                          'title': 'Proxy Advocate Assignment',
                          'text':
                              'You have been assigned as proxy advocate for hearing date of case $caseNumber on $newHearingDateStr.',
                          'send_to': [assignedToUserId],
                          'route_page': 'calendar_hearings$newDateSuffix',
                        },
                      ),
                    );
                  }
                } else if (!dateChanged && assignedToId != null) {
                  // If date hasn't changed and assignee hasn't changed but still assigned, send assignment notification
                  ops.add(
                    SyncOp(
                      tableName: 'notifications',
                      type: SyncType.insert,
                      data: {
                        'id': const Uuid().v4(),
                        'title': 'Proxy Advocate Assignment',
                        'text':
                            'You have been assigned as proxy advocate for hearing date of case $caseNumber on $newHearingDateStr.',
                        'send_to': [assignedToUserId],
                        'route_page': 'calendar_hearings$newDateSuffix',
                      },
                    ),
                  );
                }
              }
            } catch (e) {
              debugPrint(
                'ApprovalActionHandler: Failed to create notification for hearing date update: $e',
              );
            }
          }

          if (!context.mounted) return false;
          await LocalToCloud.syncData(
            context: context,
            popOnSuccess: false,
            ops: ops,
          );

          ToastService.show(
            'Hearing date update request approved successfully',
          );
          onSuccess();
          onClose?.call();
          return true;
        }
        return false;
      }

      // ── Handle other table updates (existing logic) ────────────────────

      final confirmed = await showApproveConfirmDialog(
        context: context,
        approvalType: approvalType ?? 'Insert',
      );

      if (confirmed == true) {
        final targetData = _parseApprovalData(approval.approval.newData);
        final rowId = approval.approval.updateOrDeleteRowId;

        if (rowId == null || rowId.isEmpty) {
          ToastService.show('Update row ID is missing', type: ToastType.error);
          return false;
        }

        // Resolve requester to users.user_id (Supabase Auth UID)
        final requesterUserId = await _resolveRecipientUserId(
          approval.approval.actionBy,
        );

        // ── Handle status change from Closed to Ongoing (cases table) ──
        if (approval.approval.relatedTableName == 'cases' &&
            targetData.containsKey('case_status')) {
          try {
            final newStatus = targetData['case_status']?.toString();
            if (newStatus == 'Ongoing') {
              // Get old case data to check previous status
              final oldCase = await (AppDatabase.instance.select(
                AppDatabase.instance.cases,
              )..where((t) => t.id.equals(rowId))).getSingleOrNull();

              if (oldCase != null && oldCase.caseStatus == 'Closed') {
                // Status is changing from Closed to Ongoing
                // Delete old final_order_judgement_file from storage
                if (oldCase.finalOrderJudgementFile != null &&
                    oldCase.finalOrderJudgementFile!.isNotEmpty) {
                  await _deleteFileByUrl(oldCase.finalOrderJudgementFile!);
                  debugPrint(
                    'ApprovalActionHandler: ✓ Deleted final_order_judgement_file on status change to Ongoing',
                  );
                }

                // Reset related fields to null
                targetData['verdict'] = null;
                targetData['decision_date'] = null;
                targetData['final_order_judgement_file'] = null;

                debugPrint(
                  'ApprovalActionHandler: ✓ Reset verdict, decision_date, and final_order_judgement_file to null',
                );
              }
            }
          } catch (e) {
            debugPrint(
              'ApprovalActionHandler: Failed to handle Closed to Ongoing status change: $e',
            );
          }
        }

        // ── Delete old final_order_judgement_file if being updated (cases table) ──
        if (approval.approval.relatedTableName == 'cases' &&
            targetData.containsKey('final_order_judgement_file')) {
          try {
            final oldCase = await (AppDatabase.instance.select(
              AppDatabase.instance.cases,
            )..where((t) => t.id.equals(rowId))).getSingleOrNull();

            if (oldCase != null &&
                oldCase.finalOrderJudgementFile != null &&
                oldCase.finalOrderJudgementFile!.isNotEmpty) {
              await _deleteFileByUrl(oldCase.finalOrderJudgementFile!);
              debugPrint(
                'ApprovalActionHandler: ✓ Deleted old final_order_judgement_file',
              );
            }
          } catch (e) {
            debugPrint(
              'ApprovalActionHandler: Failed to delete old final_order_judgement_file: $e',
            );
          }
        }

        // ── Delete old file if being updated (expenses table) ──
        if (approval.approval.relatedTableName == 'expenses' &&
            targetData.containsKey('expence_file_url') &&
            targetData['expence_file_url'] != null) {
          try {
            final oldExpense = await (AppDatabase.instance.select(
              AppDatabase.instance.expenses,
            )..where((t) => t.id.equals(rowId))).getSingleOrNull();

            if (oldExpense != null &&
                oldExpense.expenceFileUrl != null &&
                oldExpense.expenceFileUrl!.isNotEmpty &&
                oldExpense.expenceFileUrl != targetData['expence_file_url']) {
              await _deleteFileByUrl(oldExpense.expenceFileUrl!);
              debugPrint(
                'ApprovalActionHandler: ✓ Deleted old expence_file_url for expenses row $rowId',
              );
            }
          } catch (e) {
            debugPrint(
              'ApprovalActionHandler: Failed to delete old expense file: $e',
            );
          }
        }

        // ── Delete old file if being updated (recurring_expense_header table) ──
        if (approval.approval.relatedTableName == 'recurring_expense_header' &&
            targetData.containsKey('file_upload_url') &&
            targetData['file_upload_url'] != null) {
          try {
            final oldHeader = await (AppDatabase.instance.select(
              AppDatabase.instance.recurringExpenseHeaders,
            )..where((t) => t.id.equals(rowId))).getSingleOrNull();

            if (oldHeader != null &&
                oldHeader.fileUploadUrl != null &&
                oldHeader.fileUploadUrl!.isNotEmpty &&
                oldHeader.fileUploadUrl != targetData['file_upload_url']) {
              await _deleteFileByUrl(oldHeader.fileUploadUrl!);
              debugPrint(
                'ApprovalActionHandler: ✓ Deleted old file_upload_url for recurring_expense_header row $rowId',
              );
            }
          } catch (e) {
            debugPrint(
              'ApprovalActionHandler: Failed to delete old recurring expense file: $e',
            );
          }
        }

        // ── Duplicate Check (District) ─────────────────────────────────────────
        if (approval.approval.relatedTableName == 'district') {
          // firm_id was removed from district (global data) — strip it from
          // legacy pending-approval payloads before applying.
          targetData.remove('firm_id');
          final name = targetData['district_name']?.toString();
          final state = targetData['state']?.toString();

          if (name != null && state != null) {
            final existing =
                await (AppDatabase.instance.select(
                      AppDatabase.instance.districts,
                    )..where(
                      (t) =>
                          (t.districtName.equals(name)) &
                          (t.state.equals(state)) &
                          (t.rowDeleted.equals(false)) &
                          (t.id.equals(rowId).not()),
                    ))
                    .getSingleOrNull();

            if (existing != null) {
              if (!context.mounted) return false;
              await ConfirmationDialog.show(
                context: context,
                title: 'District already exists',
                message:
                    'A district with the name "${existing.districtName}" in "${existing.state}" already exists in the system. This request cannot be approved to avoid duplicate records.',
                confirmText: 'OK',
                showCancelButton: false,
                barrierDismissible: false,
                onConfirm: () {},
              );
              return false;
            }
          }
        }

        // Extract hearings data if present (for cases table)
        // Check both 'hearings' and 'hearing_dates' keys for backward compatibility
        final List<dynamic>? hearingsData = targetData['hearing_dates'] != null
            ? (targetData['hearing_dates'] as List<dynamic>)
            : targetData['hearings'] != null
            ? (targetData['hearings'] as List<dynamic>)
            : null;

        // Remove hearings from targetData before updating cases table
        if (hearingsData != null) {
          targetData.remove('hearing_dates');
          targetData.remove('hearings');
        }

        // Remove last_hearing_summary from targetData - it belongs to hearing_date table, not cases
        // The summary update is already handled via the hearing_dates array above
        targetData.remove('last_hearing_summary');

        // Payment approvals store a nested display-only summary alongside the
        // real expenses update. It must never be sent as a database column.
        targetData.remove('_payment_approval_details');

        // Convert epoch millisecond timestamps to ISO 8601 for Supabase
        // Drift's toJson serializes DateTime as milliseconds since epoch,
        // but Supabase/PostgreSQL expects ISO 8601 string format
        _convertDateFieldsToIso8601(targetData);

        if (!context.mounted) return false;

        // Prepare sync operations
        final List<SyncOp> ops = [
          // 1. The actual data update
          SyncOp(
            tableName: approval.approval.relatedTableName ?? '',
            type: SyncType.update,
            data: {'id': rowId, ...targetData},
            action: 'Approve Update',
            description:
                'Approved update of ${approval.approval.relatedTableName}: ${approval.approval.description}',
          ),
        ];

        // 2. Handle hearing dates if present (for cases table)
        if (hearingsData != null && hearingsData.isNotEmpty) {
          for (final hearing in hearingsData) {
            final hearingMap = Map<String, dynamic>.from(hearing as Map);
            final hearingId = hearingMap['id'] as String?;

            // Convert epoch millisecond timestamps to ISO 8601 for Supabase
            _convertDateFieldsToIso8601(hearingMap);

            // If hearing has an ID, it's an update; otherwise, it's an insert
            if (hearingId != null && hearingId.isNotEmpty) {
              ops.add(
                SyncOp(
                  tableName: 'hearing_date',
                  type: SyncType.update,
                  data: hearingMap,
                  action: 'Approve Hearing Date Update',
                  description: 'Approved hearing date update for case',
                ),
              );
            } else {
              ops.add(
                SyncOp(
                  tableName: 'hearing_date',
                  type: SyncType.insert,
                  data: hearingMap,
                  action: 'Approve Hearing Date Insert',
                  description: 'Approved hearing date insertion for case',
                ),
              );
            }
          }
        }

        // 3. Update approval status
        ops.add(
          SyncOp(
            tableName: 'global_approval',
            type: SyncType.update,
            data: {
              'id': approval.approval.id,
              'status': 'Approved',
              'approved_by': Globals.userDetails?.id,
              'approved_date': DateTime.now().toIso8601String(),
            },
            action: 'Approve Request',
            description: 'Updated global_approval status to Approved',
          ),
        );

        // 4. Notify requester
        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            data: {
              'id': const Uuid().v4(),
              'title': 'Request Approved',
              'text':
                  'Your update request for ${_formatTableName(approval.approval.relatedTableName ?? '')} has been approved.',
              'send_to': [requesterUserId],
              'route_page': _routePageForTable(
                approval.approval.relatedTableName,
              ),
            },
          ),
        );

        await LocalToCloud.syncData(
          context: context,
          popOnSuccess: false,
          ops: ops,
        );

        ToastService.show('Update request approved successfully');
        onSuccess();
        onClose?.call();
        return true;
      }
      return false;
    }

    // ── Handle Delete Approval ──────────────────────────────────────────────
    if (approvalType == 'Delete') {
      final rowId = approval.approval.updateOrDeleteRowId;

      if (rowId == null || rowId.isEmpty) {
        ToastService.show('Delete row ID is missing', type: ToastType.error);
        return false;
      }

      // ── Handle hearing_date table delete ────────────────────────────────
      if (approval.approval.relatedTableName == 'hearing_date') {
        final confirmed = await showApproveConfirmDialog(
          context: context,
          approvalType: 'Delete',
        );

        if (confirmed == true) {
          if (!context.mounted) return false;

          // Resolve requester to users.user_id (Supabase Auth UID)
          final requesterUserId = await _resolveRecipientUserId(
            approval.approval.actionBy,
          );

          // Get the hearing date to check if it has a summary (is last hearing)
          final hearingToDelete = await (AppDatabase.instance.select(
            AppDatabase.instance.hearingDates,
          )..where((t) => t.id.equals(rowId))).getSingleOrNull();

          final List<SyncOp> ops = [
            // 1. Soft delete the hearing date
            SyncOp(
              tableName: 'hearing_date',
              type: SyncType.update,
              data: {'id': rowId, 'row_deleted': true},
              action: 'Approve Hearing Date Delete',
              description:
                  'Approved delete of hearing date: ${approval.approval.description}',
            ),
          ];

          // If this hearing had a summary, update the case's last_hearing_summary
          if (hearingToDelete != null &&
              hearingToDelete.summary != null &&
              hearingToDelete.summary!.isNotEmpty) {
            final caseId = hearingToDelete.caseId;
            if (caseId != null) {
              try {
                // Find the new last hearing date (most recent with summary)
                await (AppDatabase.instance.select(
                        AppDatabase.instance.hearingDates,
                      )
                      ..where(
                        (t) =>
                            (t.caseId.equals(caseId)) &
                            (t.rowDeleted.equals(false)) &
                            (t.id.equals(rowId).not()) &
                            (t.summary.isNotNull()),
                      )
                      ..orderBy([(t) => OrderingTerm.desc(t.date)])
                      ..limit(1))
                    .getSingleOrNull();

                // If there's a new last hearing, it already has its summary
                // No additional update needed as summary is already set
              } catch (e) {
                debugPrint(
                  'ApprovalActionHandler: Failed to find new last hearing after delete: $e',
                );
              }
            }
          }

          // 2. Update approval status
          ops.add(
            SyncOp(
              tableName: 'global_approval',
              type: SyncType.update,
              data: {
                'id': approval.approval.id,
                'status': 'Approved',
                'approved_by': Globals.userDetails?.id,
                'approved_date': DateTime.now().toIso8601String(),
              },
              action: 'Approve Request',
              description: 'Updated global_approval status to Approved',
            ),
          );

          // 3. Notify requester
          ops.add(
            SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              data: {
                'id': const Uuid().v4(),
                'title': 'Request Approved',
                'text': 'Your hearing date delete request has been approved.',
                'send_to': [requesterUserId],
                'route_page': 'calendar_hearings',
              },
            ),
          );

          if (!context.mounted) return false;
          await LocalToCloud.syncData(
            context: context,
            popOnSuccess: false,
            ops: ops,
          );

          ToastService.show(
            'Hearing date delete request approved successfully',
          );
          onSuccess();
          onClose?.call();
          return true;
        }
        return false;
      }

      // ── In-use check (District) ──────────────────────────────────────────
      if (approval.approval.relatedTableName == 'district') {
        // An old case using it may not be on this device (partial sync).
        if (!await SyncOnDemand.ensureWhere('cases', 'district_id', rowId)) {
          ToastService.show(
            'Could not check the cases using this district. Check your internet connection.',
            type: ToastType.error,
          );
          return false;
        }
        final inUse =
            await (AppDatabase.instance.select(AppDatabase.instance.cases)
                  ..where((t) => t.districtId.equals(rowId))
                  ..limit(1))
                .getSingleOrNull();

        if (inUse != null) {
          if (!context.mounted) return false;
          await ConfirmationDialog.show(
            context: context,
            title: 'Cannot Approve Delete',
            message:
                'This district is currently in use in one or more cases and cannot be deleted.',
            confirmText: 'OK',
            showCancelButton: false,
            barrierDismissible: false,
            onConfirm: () {},
          );
          return false;
        }
      }

      if (!context.mounted) return false;
      final confirmed = await showApproveConfirmDialog(
        context: context,
        approvalType: 'Delete',
      );

      if (confirmed == true) {
        if (!context.mounted) return false;

        // Resolve requester to users.user_id (Supabase Auth UID)
        final requesterUserId = await _resolveRecipientUserId(
          approval.approval.actionBy,
        );

        // ── Delete files from storage before soft-deleting the row ─────────
        // For delete approvals, the file URL is on the existing row (in DB).
        // Fetch the row and clean up any attached files in Supabase storage.
        try {
          if (approval.approval.relatedTableName == 'cases') {
            final caseRow = await (AppDatabase.instance.select(
              AppDatabase.instance.cases,
            )..where((t) => t.id.equals(rowId))).getSingleOrNull();

            if (caseRow != null &&
                caseRow.finalOrderJudgementFile != null &&
                caseRow.finalOrderJudgementFile!.isNotEmpty) {
              await _deleteFileByUrl(caseRow.finalOrderJudgementFile!);
              debugPrint(
                'ApprovalActionHandler: ✓ Deleted final_order_judgement_file for cases row $rowId on delete approval',
              );
            }
          } else if (approval.approval.relatedTableName == 'expenses') {
            final expense = await (AppDatabase.instance.select(
              AppDatabase.instance.expenses,
            )..where((t) => t.id.equals(rowId))).getSingleOrNull();

            if (expense != null &&
                expense.expenceFileUrl != null &&
                expense.expenceFileUrl!.isNotEmpty) {
              await _deleteFileByUrl(expense.expenceFileUrl!);
              debugPrint(
                'ApprovalActionHandler: ✓ Deleted expence_file_url for expenses row $rowId on delete approval',
              );
            }
          } else if (approval.approval.relatedTableName ==
              'recurring_expense_header') {
            final header = await (AppDatabase.instance.select(
              AppDatabase.instance.recurringExpenseHeaders,
            )..where((t) => t.id.equals(rowId))).getSingleOrNull();

            if (header != null &&
                header.fileUploadUrl != null &&
                header.fileUploadUrl!.isNotEmpty) {
              await _deleteFileByUrl(header.fileUploadUrl!);
              debugPrint(
                'ApprovalActionHandler: ✓ Deleted file_upload_url for recurring_expense_header row $rowId on delete approval',
              );
            }
          }
        } catch (e) {
          debugPrint(
            'ApprovalActionHandler: Failed to delete file for delete approval: $e',
          );
        }

        if (!context.mounted) return false;

        // Build ops list dynamically to include hearing date deletions for cases
        final List<SyncOp> ops = [
          // 1. The actual data delete (soft-delete)
          SyncOp(
            tableName: approval.approval.relatedTableName ?? '',
            type: SyncType.update,
            data: {'id': rowId, 'row_deleted': true},
            action: 'Approve Delete',
            description:
                'Approved delete of ${approval.approval.relatedTableName}: ${approval.approval.description}',
          ),
        ];

        // 1b. If deleting a case, also soft-delete all associated hearing dates
        if (approval.approval.relatedTableName == 'cases') {
          try {
            final caseHearingDates =
                await (AppDatabase.instance.select(
                      AppDatabase.instance.hearingDates,
                    )..where(
                      (t) =>
                          (t.caseId.equals(rowId)) &
                          (t.rowDeleted.equals(false)),
                    ))
                    .get();

            for (final hearing in caseHearingDates) {
              ops.add(
                SyncOp(
                  tableName: 'hearing_date',
                  type: SyncType.update,
                  data: {'id': hearing.id, 'row_deleted': true},
                  action: 'Delete Hearing Date',
                  description:
                      'Deleted hearing date associated with case: ${approval.approval.description}',
                ),
              );
            }
          } catch (e) {
            debugPrint(
              'ApprovalActionHandler: Failed to fetch hearing dates for case delete: $e',
            );
          }
        }

        // 2. Update approval status
        ops.add(
          SyncOp(
            tableName: 'global_approval',
            type: SyncType.update,
            data: {
              'id': approval.approval.id,
              'status': 'Approved',
              'approved_by': Globals.userDetails?.id,
              'approved_date': DateTime.now().toIso8601String(),
            },
            action: 'Approve Request',
            description: 'Updated global_approval status to Approved',
          ),
        );

        // 3. Notify requester
        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            data: {
              'id': const Uuid().v4(),
              'title': 'Request Approved',
              'text':
                  'Your delete request for ${_formatTableName(approval.approval.relatedTableName ?? '')} has been approved.',
              'send_to': [requesterUserId],
              'route_page': _routePageForTable(
                approval.approval.relatedTableName,
              ),
            },
          ),
        );

        if (!context.mounted) return false;
        await LocalToCloud.syncData(
          context: context,
          popOnSuccess: false,
          ops: ops,
        );

        ToastService.show('Delete request approved successfully');
        onSuccess();
        onClose?.call();
        return true;
      }
      return false;
    }

    // ── Handle Insert Approval ──────────────────────────────────────────────
    if (approvalType != 'Insert') {
      ToastService.show(
        'Unknown approval type: $approvalType',
        type: ToastType.error,
      );
      return false;
    }

    final confirmed = await showApproveConfirmDialog(
      context: context,
      approvalType: 'Insert',
    );

    if (confirmed == true) {
      final targetData = _parseApprovalData(approval.approval.newData);

      // The request may have been raised while the firm was under its plan
      // limits; re-check now that it is actually being created.
      if (!await _withinSubscriptionLimits(
        approval.approval.relatedTableName,
        targetData,
      )) {
        return false;
      }

      // ── Handle hearing_date table specific logic ─────────────────────
      if (approval.approval.relatedTableName == 'hearing_date') {
        final caseId = targetData['case_id'] as String?;
        final summary = targetData['summary'] as String?;

        if (!context.mounted) return false;

        // Prepare sync operations list
        final List<SyncOp> ops = [];

        // If this is the last hearing date (has summary), update the case's last_hearing_summary
        if (caseId != null && summary != null && summary.isNotEmpty) {
          try {
            // Find the previous last hearing date for this case
            final previousLastHearing =
                await (AppDatabase.instance.select(
                        AppDatabase.instance.hearingDates,
                      )
                      ..where(
                        (t) =>
                            (t.caseId.equals(caseId)) &
                            (t.rowDeleted.equals(false)) &
                            (t.summary.isNotNull()),
                      )
                      ..orderBy([(t) => OrderingTerm.desc(t.date)])
                      ..limit(1))
                    .getSingleOrNull();

            // If there was a previous last hearing, update its summary to null
            if (previousLastHearing != null) {
              ops.add(
                SyncOp(
                  tableName: 'hearing_date',
                  type: SyncType.update,
                  data: {'id': previousLastHearing.id, 'summary': null},
                  action: 'Update Previous Last Hearing',
                  description:
                      'Removed summary from previous last hearing date',
                ),
              );
            }
          } catch (e) {
            debugPrint(
              'ApprovalActionHandler: Failed to update previous last hearing: $e',
            );
          }
        }

        // Remove last_hearing_date_id - it's not a real column in hearing_date table
        // It was added by the form for tracking purposes only
        targetData.remove('last_hearing_date_id');

        // Remove case display fields - they're only for UI display, not for syncing
        targetData.remove('case_number');
        targetData.remove('court_proceeding');
        targetData.remove('applicant_name');
        targetData.remove('applicant_client_id');
        targetData.remove('respondent_name');
        targetData.remove('respondent_client_id');

        // Extract assigned_to for notification before removing display fields
        final assignedToId = targetData['assigned_to'] as String?;
        final caseIdForNotification = targetData['case_id'] as String?;
        final dateForNotification = targetData['date'];

        // Resolve notification recipients to users.user_id (Supabase Auth UID)
        final requesterUserId = await _resolveRecipientUserId(
          approval.approval.actionBy,
        );
        final assignedToUserId = await _resolveRecipientUserId(assignedToId);

        // Normalize hearing date to format "2026-04-24 00:00:00+00" (no time component)
        final dateValue = targetData['date'];
        if (dateValue != null) {
          DateTime? parsedDate;
          if (dateValue is String) {
            parsedDate = DateTime.tryParse(dateValue);
          } else if (dateValue is int) {
            parsedDate = DateTime.fromMillisecondsSinceEpoch(dateValue);
          } else if (dateValue is DateTime) {
            parsedDate = dateValue;
          }

          if (parsedDate != null) {
            final normalizedDate = DateTime.utc(
              parsedDate.year,
              parsedDate.month,
              parsedDate.day,
            );
            targetData['date'] =
                '${normalizedDate.toIso8601String().split('T').first} 00:00:00+00';
          }
        }

        // Remove summary if date is in the future (summary should only be for past/today dates)
        if (dateValue != null) {
          DateTime? parsedDate;
          if (dateValue is String) {
            parsedDate = DateTime.tryParse(dateValue);
          } else if (dateValue is int) {
            parsedDate = DateTime.fromMillisecondsSinceEpoch(dateValue);
          } else if (dateValue is DateTime) {
            parsedDate = dateValue;
          }

          if (parsedDate != null) {
            final today = DateTime.now();
            final todayDate = DateTime(today.year, today.month, today.day);
            final hearingDateOnly = DateTime(
              parsedDate.year,
              parsedDate.month,
              parsedDate.day,
            );
            final isFutureDate = hearingDateOnly.isAfter(todayDate);

            if (isFutureDate) {
              targetData.remove('summary');
            }
          }
        }

        // Convert epoch millisecond timestamps to ISO 8601 for Supabase
        _convertDateFieldsToIso8601(targetData);

        // 1. Insert the new hearing date
        ops.add(
          SyncOp(
            tableName: 'hearing_date',
            type: SyncType.insert,
            data: targetData,
            action: 'Approve Hearing Date Insertion',
            description:
                'Approved insertion of hearing date: ${approval.approval.description}',
          ),
        );

        // 2. Update approval status
        ops.add(
          SyncOp(
            tableName: 'global_approval',
            type: SyncType.update,
            data: {
              'id': approval.approval.id,
              'status': 'Approved',
              'approved_by': Globals.userDetails?.id,
              'approved_date': DateTime.now().toIso8601String(),
            },
            action: 'Approve Request',
            description: 'Updated global_approval status to Approved',
          ),
        );

        // 3. Notify requester
        ops.add(
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            data: {
              'id': const Uuid().v4(),
              'title': 'Request Approved',
              'text': 'Your hearing date insertion request has been approved.',
              'send_to': [requesterUserId],
              'route_page': 'calendar_hearings',
            },
          ),
        );

        // 4. Notify proxy advocate if assigned
        if (assignedToId != null && caseIdForNotification != null) {
          try {
            // Get case number from database
            final caseData =
                await (AppDatabase.instance.select(AppDatabase.instance.cases)
                      ..where((t) => t.id.equals(caseIdForNotification)))
                    .getSingleOrNull();

            if (caseData != null) {
              final caseNumber = caseData.caseNumber ?? 'N/A';

              // Parse date for notification message
              String hearingDateStr = 'N/A';
              if (dateForNotification != null) {
                DateTime? parsedDate;
                if (dateForNotification is String) {
                  parsedDate = DateTime.tryParse(dateForNotification);
                } else if (dateForNotification is int) {
                  parsedDate = DateTime.fromMillisecondsSinceEpoch(
                    dateForNotification,
                  );
                } else if (dateForNotification is DateTime) {
                  parsedDate = dateForNotification;
                }

                if (parsedDate != null) {
                  hearingDateStr =
                      '${parsedDate.day.toString().padLeft(2, '0')}/${parsedDate.month.toString().padLeft(2, '0')}/${parsedDate.year}';
                }
              }

              // Build calendar_hearings route with hearing date when available
              String hearingDateRouteSuffix = '';
              if (dateForNotification != null) {
                DateTime? pd;
                if (dateForNotification is String) {
                  pd = DateTime.tryParse(dateForNotification);
                } else if (dateForNotification is int) {
                  pd = DateTime.fromMillisecondsSinceEpoch(dateForNotification);
                } else if (dateForNotification is DateTime) {
                  pd = dateForNotification;
                }
                if (pd != null) {
                  hearingDateRouteSuffix =
                      ':${pd.toIso8601String().split('T').first}';
                }
              }

              ops.add(
                SyncOp(
                  tableName: 'notifications',
                  type: SyncType.insert,
                  data: {
                    'id': const Uuid().v4(),
                    'title': 'Proxy Advocate Assignment',
                    'text':
                        'You have been assigned as proxy advocate for hearing date of case $caseNumber on $hearingDateStr.',
                    'send_to': [assignedToUserId],
                    'route_page': 'calendar_hearings$hearingDateRouteSuffix',
                  },
                ),
              );
            }
          } catch (e) {
            debugPrint(
              'ApprovalActionHandler: Failed to create proxy advocate notification: $e',
            );
          }
        }

        if (!context.mounted) return false;
        await LocalToCloud.syncData(
          context: context,
          popOnSuccess: false,
          ops: ops,
        );

        ToastService.show('Hearing date request approved successfully');
        onSuccess();
        onClose?.call();
        return true;
      }

      // ── Handle other table insertions (existing logic) ─────────────────

      // Resolve requester to users.user_id (Supabase Auth UID)
      final requesterUserId = await _resolveRecipientUserId(
        approval.approval.actionBy,
      );

      // ── Extract embedded recurring expense entries (recurring_expense_header) ──
      final List<dynamic>? recurringExpenses =
          targetData['_recurring_expenses'] is List
          ? targetData['_recurring_expenses'] as List<dynamic>
          : null;
      if (recurringExpenses != null) {
        targetData.remove('_recurring_expenses');
      }

      // ── Duplicate Check (District) ───────────────────────────────────────────
      if (approval.approval.relatedTableName == 'district') {
        // firm_id was removed from district (global data) — strip it from
        // legacy pending-approval payloads before applying.
        targetData.remove('firm_id');
        final name = targetData['district_name']?.toString();
        final state = targetData['state']?.toString();

        if (name != null && state != null) {
          final existing =
              await (AppDatabase.instance.select(AppDatabase.instance.districts)
                    ..where(
                      (t) =>
                          (t.districtName.equals(name)) &
                          (t.state.equals(state)) &
                          (t.rowDeleted.equals(false)),
                    ))
                  .getSingleOrNull();

          if (existing != null) {
            if (!context.mounted) return false;
            await ConfirmationDialog.show(
              context: context,
              title: 'District already exists',
              message:
                  'A district with the name "${existing.districtName}" in "${existing.state}" already exists in the system. This request cannot be approved to avoid duplicate records.',
              confirmText: 'OK',
              showCancelButton: false,
              barrierDismissible: false,
              onConfirm: () {},
            );
            return false;
          }
        }
      }

      // Extract hearings data if present (for cases table)
      // Check both 'hearings' and 'hearing_dates' keys for backward compatibility
      final List<dynamic>? hearingsData = targetData['hearing_dates'] != null
          ? (targetData['hearing_dates'] as List<dynamic>)
          : targetData['hearings'] != null
          ? (targetData['hearings'] as List<dynamic>)
          : null;

      // Remove hearings from targetData before inserting into cases table
      if (hearingsData != null) {
        targetData.remove('hearing_dates');
        targetData.remove('hearings');
      }

      // Remove last_hearing_summary from targetData - it belongs to hearing_date table, not cases
      targetData.remove('last_hearing_summary');

      // Convert epoch millisecond timestamps to ISO 8601 for Supabase
      _convertDateFieldsToIso8601(targetData);

      if (!context.mounted) return false;

      // Prepare sync operations
      final List<SyncOp> ops = [
        // 1. The actual data insertion
        SyncOp(
          tableName: approval.approval.relatedTableName ?? '',
          type: SyncType.insert,
          data: targetData,
          action: 'Approve Insertion',
          description:
              'Approved insertion of ${approval.approval.relatedTableName}: ${approval.approval.description}',
        ),
      ];

      // 2. Insert hearing dates if present (for cases table)
      if (hearingsData != null && hearingsData.isNotEmpty) {
        for (final hearing in hearingsData) {
          final hearingMap = Map<String, dynamic>.from(hearing as Map);

          // Convert epoch millisecond timestamps to ISO 8601 for Supabase
          _convertDateFieldsToIso8601(hearingMap);

          ops.add(
            SyncOp(
              tableName: 'hearing_date',
              type: SyncType.insert,
              data: hearingMap,
              action: 'Approve Hearing Date',
              description: 'Approved hearing date insertion for case',
            ),
          );
        }
      }

      // 2b. Insert embedded recurring expense entries (recurring_expense_header)
      if (recurringExpenses != null && recurringExpenses.isNotEmpty) {
        for (final entry in recurringExpenses) {
          final entryMap = Map<String, dynamic>.from(entry as Map);
          _convertDateFieldsToIso8601(entryMap);
          ops.add(
            SyncOp(
              tableName: 'expenses',
              type: SyncType.insert,
              data: entryMap,
              action: 'Approve Recurring Expense Entry',
              description: 'Approved recurring expense entry insertion',
            ),
          );
        }
      }

      // 3. Update approval status
      ops.add(
        SyncOp(
          tableName: 'global_approval',
          type: SyncType.update,
          data: {
            'id': approval.approval.id,
            'status': 'Approved',
            'approved_by': Globals.userDetails?.id,
            'approved_date': DateTime.now().toIso8601String(),
          },
          action: 'Approve Request',
          description: 'Updated global_approval status to Approved',
        ),
      );

      // 4. Notify requester
      ops.add(
        SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          data: {
            'id': const Uuid().v4(),
            'title': 'Request Approved',
            'text':
                'Your request for ${_formatTableName(approval.approval.relatedTableName ?? '')} has been approved.',
            'send_to': [requesterUserId],
            'route_page': _routePageForTable(
              approval.approval.relatedTableName,
            ),
          },
        ),
      );

      await LocalToCloud.syncData(
        context: context,
        popOnSuccess: false,
        ops: ops,
      );

      ToastService.show('Request approved successfully');
      onSuccess();
      onClose?.call();
      return true;
    }
    return false;
  }

  /// Handles deny action
  /// Returns true if denial was successful
  static Future<bool> handleDeny({
    required BuildContext context,
    required ApprovalWithUser approval,
    required VoidCallback onSuccess,
    required VoidCallback? onClose,
  }) async {
    final result = await showDenyDialog(context: context);

    if (result != null && result['confirmed'] == true) {
      final reason = result['reason'] as String;

      // Resolve requester to users.user_id (Supabase Auth UID)
      final requesterUserId = await _resolveRecipientUserId(
        approval.approval.actionBy,
      );

      // ── Handle hearing_date table deny ──────────────────────────────────
      if (approval.approval.relatedTableName == 'hearing_date') {
        if (!context.mounted) return false;
        await LocalToCloud.syncData(
          context: context,
          popOnSuccess: false,
          ops: [
            SyncOp(
              tableName: 'global_approval',
              type: SyncType.update,
              data: {
                'id': approval.approval.id,
                'status': 'Denied',
                'denied_by': Globals.userDetails?.id,
                'denied_date': DateTime.now().toIso8601String(),
                'denied_reason': reason,
              },
              action: 'Deny Hearing Date Request',
              description: 'Denied request for hearing date. Reason: $reason',
            ),
            SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              data: {
                'id': const Uuid().v4(),
                'title': 'Request Denied',
                'text':
                    'Your hearing date request has been denied. Reason: $reason',
                'send_to': [requesterUserId],
                'route_page': 'calendar_hearings',
              },
            ),
          ],
        );

        if (!context.mounted) return false;
        ToastService.show('Hearing date request denied successfully');
        onSuccess();
        onClose?.call();
        return true;
      }

      // ── Delete files from storage for cases table ─────────────────────────
      if (approval.approval.relatedTableName == 'cases') {
        final newData = _parseApprovalData(approval.approval.newData);

        // For Insert: Delete the new final_order_judgement_file if present
        if (approval.approval.approvalType == 'Insert') {
          if (newData.containsKey('final_order_judgement_file') &&
              newData['final_order_judgement_file'] != null) {
            await _deleteFileByUrl(
              newData['final_order_judgement_file'] as String,
            );
          }
        }

        // For Update: Delete the new final_order_judgement_file if being updated
        if (approval.approval.approvalType == 'Update') {
          if (newData.containsKey('final_order_judgement_file') &&
              newData['final_order_judgement_file'] != null) {
            await _deleteFileByUrl(
              newData['final_order_judgement_file'] as String,
            );
          }
        }
      }

      // ── Delete files from storage for expenses table ──────────────────────
      if (approval.approval.relatedTableName == 'expenses') {
        final newData = _parseApprovalData(approval.approval.newData);

        // For Insert: Delete the new expence_file_url if present
        if (approval.approval.approvalType == 'Insert') {
          if (newData.containsKey('expence_file_url') &&
              newData['expence_file_url'] != null) {
            await _deleteFileByUrl(newData['expence_file_url'] as String);
          }
        }

        // For Update: Delete the new expence_file_url if being updated
        if (approval.approval.approvalType == 'Update') {
          if (newData.containsKey('expence_file_url') &&
              newData['expence_file_url'] != null) {
            await _deleteFileByUrl(newData['expence_file_url'] as String);
          }
        }
      }

      // ── Delete files from storage for recurring_expense_header table ─────
      if (approval.approval.relatedTableName == 'recurring_expense_header') {
        final newData = _parseApprovalData(approval.approval.newData);

        // For Insert: Delete the new file_upload_url if present, and also
        // any files attached to the embedded recurring expense entries
        if (approval.approval.approvalType == 'Insert') {
          if (newData.containsKey('file_upload_url') &&
              newData['file_upload_url'] != null) {
            await _deleteFileByUrl(newData['file_upload_url'] as String);
          }

          // Delete files from embedded recurring expense entries
          final List<dynamic>? embeddedExpenses =
              newData['_recurring_expenses'] is List
              ? newData['_recurring_expenses'] as List<dynamic>
              : null;
          if (embeddedExpenses != null) {
            for (final entry in embeddedExpenses) {
              final entryMap = Map<String, dynamic>.from(entry as Map);
              if (entryMap.containsKey('expence_file_url') &&
                  entryMap['expence_file_url'] != null) {
                await _deleteFileByUrl(entryMap['expence_file_url'] as String);
              }
            }
          }
        }

        // For Update: Delete the new file_upload_url if being updated
        if (approval.approval.approvalType == 'Update') {
          if (newData.containsKey('file_upload_url') &&
              newData['file_upload_url'] != null) {
            await _deleteFileByUrl(newData['file_upload_url'] as String);
          }
        }
      }

      if (!context.mounted) return false;
      await LocalToCloud.syncData(
        context: context,
        popOnSuccess: false,
        ops: [
          SyncOp(
            tableName: 'global_approval',
            type: SyncType.update,
            data: {
              'id': approval.approval.id,
              'status': 'Denied',
              'denied_by': Globals.userDetails?.id,
              'denied_date': DateTime.now().toIso8601String(),
              'denied_reason': reason,
            },
            action: 'Deny Request',
            description:
                'Denied request for ${approval.approval.relatedTableName}. Reason: $reason',
          ),
          SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            data: {
              'id': const Uuid().v4(),
              'title': 'Request Denied',
              'text':
                  'Your request for ${_formatTableName(approval.approval.relatedTableName ?? '')} has been denied. Reason: $reason',
              'send_to': [requesterUserId],
              'route_page': _routePageForTable(
                approval.approval.relatedTableName,
              ),
            },
          ),
        ],
      );

      if (!context.mounted) return false;
      ToastService.show('Request denied successfully');
      onSuccess();
      onClose?.call();
      return true;
    }
    return false;
  }

  /// Helper method to delete a file from Supabase Storage by URL
  static Future<void> _deleteFileByUrl(String url) async {
    try {
      await SupabaseStorageService.deleteFileByUrl(fileUrl: url);
      debugPrint('ApprovalActionHandler: ✓ Deleted file from storage');
    } catch (e) {
      debugPrint(
        'ApprovalActionHandler: Failed to delete file from storage: $e',
      );
    }
  }

  /// Converts all DateTime fields in [data] from epoch milliseconds to ISO 8601 strings.
  /// Drift's toJson() serializes DateTime as milliseconds since epoch,
  /// but Supabase/PostgreSQL expects ISO 8601 string format.
  /// Only converts fields that are actual date/time fields.
  static void _convertDateFieldsToIso8601(Map<String, dynamic> data) {
    // List of known date/time field names that should be converted
    const dateFields = {
      'approved_date',
      'denied_date',
      'next_hearing_date',
      'decision_date',
      'case_filling_date',
      'created_at',
      'updated_at',
      'filing_date',
      'registration_date',
      'start_date',
      'end_date',
      'date',
      'hearing_date',
      'invoice_date',
    };

    for (final entry in data.entries.toList()) {
      final fieldName = entry.key;
      final rawValue = entry.value;
      if (rawValue == null) continue;

      // Only convert if this field is a known date field
      if (!dateFields.contains(fieldName)) continue;

      if (rawValue is int) {
        // Likely epoch milliseconds -> ISO 8601
        data[entry.key] = DateTime.fromMillisecondsSinceEpoch(
          rawValue,
          isUtc: true,
        ).toIso8601String();
      } else if (rawValue is String) {
        // If it's a string but looks like a number, convert it
        final parsed = int.tryParse(rawValue);
        if (parsed != null) {
          data[entry.key] = DateTime.fromMillisecondsSinceEpoch(
            parsed,
            isUtc: true,
          ).toIso8601String();
        }
        // If it's already a valid ISO string, leave it as-is
      } else if (rawValue is DateTime) {
        data[entry.key] = rawValue.toIso8601String();
      }
    }
  }
}
