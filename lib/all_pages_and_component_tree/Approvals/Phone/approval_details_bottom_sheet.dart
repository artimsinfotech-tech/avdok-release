import 'dart:convert';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/approval_card.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/case_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/client_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/hearing_date_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/invoice_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/expense_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/receipt_payment_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/Functions/uuid_resolver.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/Functions/approval_action_handler.dart';
import 'package:avdok/services/approval_service.dart';
import 'package:material_ui/material_ui.dart';

class ApprovalDetailsBottomSheet extends StatefulWidget {
  final ApprovalWithUser approval;
  final bool isSentTab;
  final VoidCallback? onApprovalAction;

  const ApprovalDetailsBottomSheet({
    super.key,
    required this.approval,
    this.isSentTab = false,
    this.onApprovalAction,
  });

  @override
  State<ApprovalDetailsBottomSheet> createState() =>
      _ApprovalDetailsBottomSheetState();
}

class _ApprovalDetailsBottomSheetState
    extends State<ApprovalDetailsBottomSheet> {
  bool _isApproving = false;
  bool _isDenying = false;
  late final Future<Map<String, Map<String, dynamic>>> _resolvedDataFuture;

  @override
  void initState() {
    super.initState();
    _resolvedDataFuture = _resolveUuidsInApprovalData(widget.approval);
  }

  ApprovalType _mapType(String? type) {
    switch (type?.toLowerCase()) {
      case 'insert':
        return ApprovalType.insert;
      case 'update':
        return ApprovalType.update;
      case 'delete':
        return ApprovalType.delete;
      default:
        return ApprovalType.insert;
    }
  }

  IconData _getStatusIcon(String? status) {
    switch (status?.toLowerCase()) {
      case 'approved':
        return Icons.check_circle_outline;
      case 'denied':
        return Icons.cancel_outlined;
      default:
        return Icons.pending_outlined;
    }
  }

  Color _getStatusColor(String? status) {
    switch (status?.toLowerCase()) {
      case 'approved':
        return Colors.green;
      case 'denied':
        return Colors.red;
      default:
        return Colors.orange;
    }
  }

  String _formatDate(DateTime? date) {
    if (date == null) return '';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  String _formatKey(String key, {bool? isOrg}) {
    // Client-specific field naming based on org flag
    if (isOrg != null) {
      // Organization fields
      if (key == 'name' && isOrg) return 'Organization Name';
      if (key == 'contact_person_name_for_org') return 'Contact Person Name';
      if (key == 'contact_number_2' && isOrg) return 'Optional Phone Number';

      // Individual fields
      if (key == 'name' && !isOrg) return 'Name';
      if (key == 'fathers_name') return "Father's Name";
      if (key == 'spouse_name') return "Spouse's Name";
      if (key == 'contact_number_2' && !isOrg) return 'Phone Number';
    }

    // Remove '_id' suffix and format the remaining key
    String formattedKey = key;
    if (formattedKey.endsWith('_id')) {
      formattedKey = formattedKey.substring(0, formattedKey.length - 3);
    }

    return formattedKey
        .replaceAll('_', ' ')
        .split(' ')
        .map(
          (word) =>
              word.isEmpty ? '' : word[0].toUpperCase() + word.substring(1),
        )
        .join(' ');
  }

  Widget _buildHorizontalDetailItem(
    BuildContext context,
    String label,
    String value, {
    bool isChanged = false,
  }) {
    final theme = Theme.of(context);
    return Container(
      padding: isChanged ? const EdgeInsets.all(8) : null,
      decoration: isChanged
          ? BoxDecoration(
              color: theme.colorScheme.primaryContainer.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: theme.colorScheme.primary.withValues(alpha: 0.3),
              ),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (isChanged)
                Icon(Icons.circle, size: 6, color: theme.colorScheme.primary),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: isChanged ? FontWeight.w600 : FontWeight.w500,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDataPanel({
    required BuildContext context,
    required ThemeData theme,
    required Color color,
    required IconData icon,
    required String label,
    required Widget content,
  }) {
    return IntrinsicHeight(
      child: Container(
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.2),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(11),
                  topRight: Radius.circular(11),
                ),
              ),
              child: Row(
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: color,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            Padding(padding: const EdgeInsets.all(16), child: content),
          ],
        ),
      ),
    );
  }

  Widget _buildApprovalTags(
    BuildContext context,
    ApprovalType type,
    String tableName,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    Color typeColor;
    String typeLabel;
    switch (type) {
      case ApprovalType.insert:
        typeColor = Colors.green;
        typeLabel = 'Insert';
        break;
      case ApprovalType.update:
        typeColor = Colors.blue;
        typeLabel = 'Update';
        break;
      case ApprovalType.delete:
        typeColor = Colors.red;
        typeLabel = 'Delete';
        break;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _tag(theme, typeLabel.toUpperCase(), typeColor),
        const SizedBox(width: 8),
        _tag(
          theme,
          (tableName.toLowerCase() == 'recurring_expense_header')
              ? 'RECURRING EXPENSE'
              : tableName.toUpperCase().replaceAll('_', ' '),
          colorScheme.secondary,
        ),
      ],
    );
  }

  Widget _tag(ThemeData theme, String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.bold,
          fontSize: 11,
        ),
      ),
    );
  }

  Widget _buildInfoTag(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Color color,
  }) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 14),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // ── Logic: Approve Request ────────────────────────────────────────────────
  Future<void> _handleApprove(ApprovalWithUser approval) async {
    if (!mounted) return;
    setState(() => _isApproving = true);

    final success = await ApprovalActionHandler.handleApprove(
      context: context,
      approval: approval,
      onSuccess: () {
        widget.onApprovalAction?.call();
      },
      onClose: () {
        if (mounted) {
          Navigator.of(context).pop(); // Close bottom sheet
        }
      },
    );

    // Only update state if the widget is still mounted and the bottom sheet wasn't closed
    if (mounted && !success) {
      setState(() => _isApproving = false);
    }
  }

  // ── Logic: Deny Request ───────────────────────────────────────────────────
  Future<void> _handleDeny(ApprovalWithUser approval) async {
    if (!mounted) return;
    setState(() => _isDenying = true);

    final success = await ApprovalActionHandler.handleDeny(
      context: context,
      approval: approval,
      onSuccess: () {
        widget.onApprovalAction?.call();
      },
      onClose: () {
        if (mounted) {
          Navigator.of(context).pop(); // Close bottom sheet
        }
      },
    );

    // Only update state if the widget is still mounted and the bottom sheet wasn't closed
    if (mounted && !success) {
      setState(() => _isDenying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final approval = widget.approval;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Detail Header
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(16),
              topRight: Radius.circular(16),
            ),
            border: Border(
              bottom: BorderSide(
                color: colorScheme.outline.withValues(alpha: 0.8),
              ),
            ),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 10,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    color: colorScheme.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Approval Details',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              _buildApprovalTags(
                context,
                _mapType(approval.approval.approvalType),
                approval.approval.relatedTableName ?? 'General',
              ),
            ],
          ),
        ),

        // Detail Body
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Stat Cards as Tags
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _buildInfoTag(
                      context,
                      icon: _getStatusIcon(approval.approval.status),
                      label: approval.approval.status ?? 'N/A',
                      color: _getStatusColor(approval.approval.status),
                    ),
                    _buildInfoTag(
                      context,
                      icon: Icons.person_outline,
                      label: approval.actionByUser?.name ?? 'N/A',
                      color: colorScheme.secondary,
                    ),
                    if (approval.actionByUser?.terminated ?? false)
                      const TerminatedRequesterTag(
                        label: 'Requested by a terminated user',
                      ),
                    _buildInfoTag(
                      context,
                      icon: Icons.calendar_today_outlined,
                      label: _formatDate(approval.approval.createdAt),
                      color: colorScheme.tertiary,
                    ),
                  ],
                ),

                // Process Details (Approved/Denied Info)
                if (approval.approval.status?.toLowerCase() != 'pending') ...[
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (approval.approval.status?.toLowerCase() ==
                          'approved') ...[
                        _buildInfoTag(
                          context,
                          icon: Icons.check_circle_outline,
                          label:
                              'By: ${approval.approvedByUser?.name ?? 'N/A'}',
                          color: Colors.green,
                        ),
                        _buildInfoTag(
                          context,
                          icon: Icons.calendar_today_outlined,
                          label:
                              'At: ${_formatDate(approval.approval.approvedDate)}',
                          color: Colors.green,
                        ),
                      ],
                      if (approval.approval.status?.toLowerCase() ==
                          'denied') ...[
                        _buildInfoTag(
                          context,
                          icon: Icons.cancel_outlined,
                          label: 'By: ${approval.deniedByUser?.name ?? 'N/A'}',
                          color: colorScheme.error,
                        ),
                        _buildInfoTag(
                          context,
                          icon: Icons.calendar_today_outlined,
                          label:
                              'At: ${_formatDate(approval.approval.deniedDate)}',
                          color: colorScheme.error,
                        ),
                      ],
                    ],
                  ),
                  if (approval.approval.status?.toLowerCase() == 'denied' &&
                      approval.approval.deniedReason != null &&
                      approval.approval.deniedReason!.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _buildInfoTag(
                      context,
                      icon: Icons.info_outline,
                      label: 'Reason: ${approval.approval.deniedReason}',
                      color: colorScheme.error,
                    ),
                  ],
                ],
                const SizedBox(height: 24),

                // Data Comparison Panel
                if ((approval.approval.newData != null &&
                        approval.approval.newData!.isNotEmpty) ||
                    (approval.approval.oldData != null &&
                        approval.approval.oldData!.isNotEmpty))
                  FutureBuilder<Map<String, Map<String, dynamic>>>(
                    future: _resolvedDataFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Center(
                          child: Padding(
                            padding: EdgeInsets.all(32),
                            child: CircularProgressIndicator(),
                          ),
                        );
                      }

                      if (snapshot.hasError) {
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: colorScheme.errorContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Error resolving data: ${snapshot.error}',
                            style: TextStyle(
                              color: colorScheme.onErrorContainer,
                            ),
                          ),
                        );
                      }

                      final resolvedData = snapshot.data;
                      if (resolvedData == null) {
                        return const SizedBox.shrink();
                      }

                      final resolvedNewData = resolvedData['newData'] ?? {};
                      final resolvedOldData = resolvedData['oldData'] ?? {};

                      return _buildDataComparison(
                        context,
                        theme,
                        colorScheme,
                        approval,
                        resolvedNewData,
                        resolvedOldData,
                      );
                    },
                  ),

                if ((approval.approval.newData == null ||
                        approval.approval.newData!.isEmpty) &&
                    (approval.approval.oldData == null ||
                        approval.approval.oldData!.isEmpty))
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        'No data associated with this request',
                        style: TextStyle(color: colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),

        // Approve / Deny footer
        if (approval.approval.status == 'Pending' && !widget.isSentTab)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.only(
                bottomLeft: Radius.circular(16),
                bottomRight: Radius.circular(16),
              ),
              border: Border(
                top: BorderSide(
                  color: colorScheme.outline.withValues(alpha: 0.8),
                ),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isDenying ? null : () => _handleDeny(approval),
                    style:
                        OutlinedButton.styleFrom(
                          foregroundColor: colorScheme.error,
                          side: BorderSide(color: colorScheme.error),
                        ).copyWith(
                          mouseCursor: WidgetStateProperty.all(
                            SystemMouseCursors.click,
                          ),
                        ),
                    child: _isDenying
                        ? SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                colorScheme.error,
                              ),
                            ),
                          )
                        : const Text('Deny'),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: FilledButton(
                    onPressed: _isApproving
                        ? null
                        : () => _handleApprove(approval),
                    style: FilledButton.styleFrom().copyWith(
                      mouseCursor: WidgetStateProperty.all(
                        SystemMouseCursors.click,
                      ),
                    ),
                    child: _isApproving
                        ? SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                colorScheme.onPrimary,
                              ),
                            ),
                          )
                        : const Text('Approve'),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ── UUID Resolution Helper ────────────────────────────────────────────────

  /// Parses a data string that may be JSON or Dart Map .toString() format.
  Map<String, dynamic> _parseDataString(String? rawData) {
    if (rawData == null || rawData.isEmpty) return {};

    // 1. Try standard JSON decode
    try {
      dynamic decoded = jsonDecode(rawData);
      if (decoded is String) {
        decoded = jsonDecode(decoded);
      }
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (_) {}

    // 2. Fallback: parse Dart Map .toString() format {key: value, key2: value2}
    try {
      return _parseDartMapString(rawData);
    } catch (_) {}

    return {};
  }

  /// Parses Dart Map .toString() format: {key: value, key2: value2}
  Map<String, dynamic> _parseDartMapString(String raw) {
    final result = <String, dynamic>{};
    var content = raw.trim();
    if (content.startsWith('{')) content = content.substring(1);
    if (content.endsWith('}')) {
      content = content.substring(0, content.length - 1);
    }
    content = content.trim();
    if (content.isEmpty) return result;

    final entries = <String>[];
    var depth = 0;
    var current = StringBuffer();
    for (final char in content.split('')) {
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

      if (key.startsWith("'") && key.endsWith("'")) {
        key = key.substring(1, key.length - 1);
      } else if (key.startsWith('"') && key.endsWith('"')) {
        key = key.substring(1, key.length - 1);
      }

      if (value.startsWith("'") && value.endsWith("'")) {
        value = value.substring(1, value.length - 1);
      } else if (value.startsWith('"') && value.endsWith('"')) {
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

  Future<Map<String, Map<String, dynamic>>> _resolveUuidsInApprovalData(
    ApprovalWithUser approval,
  ) async {
    Map<String, dynamic> newData = {};
    Map<String, dynamic> oldData = {};

    // Decode new data
    newData = _parseDataString(approval.approval.newData);

    // Decode old data
    oldData = _parseDataString(approval.approval.oldData);

    // Resolve UUIDs in both datasets
    final resolvedNewData = await UuidResolver.resolveAll(newData);
    final resolvedOldData = await UuidResolver.resolveAll(oldData);

    return {'newData': resolvedNewData, 'oldData': resolvedOldData};
  }

  // ── Data Comparison Panel Builder ────────────────────────────────────────
  Widget _buildDataComparison(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    ApprovalWithUser approval,
    Map<String, dynamic> resolvedNewData,
    Map<String, dynamic> resolvedOldData,
  ) {
    // Determine if this is a client approval and extract org flag
    final isClientsTable =
        approval.approval.relatedTableName?.toLowerCase() == 'clients';
    bool? isOrg;
    if (isClientsTable) {
      // Try to get org flag from new or old data
      final orgValue = resolvedNewData['org'] ?? resolvedOldData['org'];
      if (orgValue is bool) {
        isOrg = orgValue;
      } else if (orgValue is String) {
        isOrg = orgValue.toLowerCase() == 'true';
      }
    }

    // Filter out ignored keys and raw UUID fields
    final ignoredKeys = [
      'id',
      'firm_id',
      'org',
      'created_at',
      'updated_at',
      'row_deleted',
    ];

    bool shouldShow(String key) {
      final lower = key.toLowerCase();
      if (ignoredKeys.contains(lower)) return false;
      if (lower.endsWith('_raw')) return false; // Hide raw UUID fields
      return true;
    }

    // Non-clients table: just filter ignored keys and raw fields
    List<MapEntry<String, dynamic>> newEntries = resolvedNewData.entries
        .where((e) => shouldShow(e.key))
        .toList();
    List<MapEntry<String, dynamic>> oldEntries = resolvedOldData.entries
        .where((e) => shouldShow(e.key))
        .toList();

    final type = (approval.approval.approvalType ?? '').toLowerCase();
    final status = approval.approval.status ?? '';

    // CASE 0: CASES TABLE - Use rich case detail UI
    final isCasesTable =
        approval.approval.relatedTableName?.toLowerCase() == 'cases';
    final isHearingDateTable =
        approval.approval.relatedTableName?.toLowerCase() == 'hearing_date';
    final isInvoiceTable =
        approval.approval.relatedTableName?.toLowerCase() == 'invoice';
    final isExpensesTable =
        approval.approval.relatedTableName?.toLowerCase() == 'expenses';
    final isRecurringTable =
        approval.approval.relatedTableName?.toLowerCase() ==
        'recurring_expense_header';
    final isReceiptPaymentTable =
        approval.approval.relatedTableName?.toLowerCase() == 'receipt_payment';

    if (isClientsTable) {
      if (type == 'delete') {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.red,
          icon: Icons.delete_outline,
          label: 'Client Data',
          content: ClientDetailContent(data: resolvedOldData),
        );
      }

      if (type == 'insert' || resolvedOldData.isEmpty) {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.green,
          icon: Icons.add_circle_outline,
          label: 'New Client',
          content: ClientDetailContent(data: resolvedNewData),
        );
      }

      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.orange,
              icon: Icons.history,
              label: 'Old Client Data',
              content: ClientDetailContent(
                data: resolvedOldData,
                oldData: resolvedNewData,
              ),
            ),
            const SizedBox(height: 16),
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.green,
              icon: Icons.new_releases_outlined,
              label: 'New Client Data',
              content: ClientDetailContent(
                data: resolvedNewData,
                oldData: resolvedOldData,
              ),
            ),
          ],
        ),
      );
    }

    if (isCasesTable) {
      // DELETE: show old data
      if (type == 'delete') {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.red,
          icon: Icons.delete_outline,
          label: 'Case Data',
          content: CaseDetailContent(
            data: resolvedOldData,
            approvalStatus: status,
            approvalType: type,
          ),
        );
      }

      // INSERT: show new data
      if (type == 'insert' || resolvedOldData.isEmpty) {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.green,
          icon: Icons.add_circle_outline,
          label: 'New Case',
          content: CaseDetailContent(
            data: resolvedNewData,
            approvalStatus: status,
            approvalType: type,
            isNewPanel: true,
          ),
        );
      }

      // UPDATE: side-by-side comparison (scrollable)
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.orange,
              icon: Icons.history,
              label: 'Old Case Data',
              content: CaseDetailContent(
                data: resolvedOldData,
                oldData:
                    resolvedNewData, // Show what changed from new perspective
                approvalStatus: status,
                approvalType: type,
                isNewPanel: false,
              ),
            ),
            const SizedBox(height: 16),
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.green,
              icon: Icons.new_releases_outlined,
              label: 'New Case Data',
              content: CaseDetailContent(
                data: resolvedNewData,
                oldData:
                    resolvedOldData, // Show what changed from old perspective
                approvalStatus: status,
                approvalType: type,
                isNewPanel: true,
              ),
            ),
          ],
        ),
      );
    }

    if (isInvoiceTable) {
      if (type == 'delete') {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.red,
          icon: Icons.delete_outline,
          label: 'Invoice Data',
          content: InvoiceDetailContent(
            data: resolvedOldData,
            approvalStatus: status,
            approvalType: type,
          ),
        );
      }

      if (type == 'insert' || resolvedOldData.isEmpty) {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.green,
          icon: Icons.add_circle_outline,
          label: 'New Invoice',
          content: InvoiceDetailContent(
            data: resolvedNewData,
            approvalStatus: status,
            approvalType: type,
            isNewPanel: true,
          ),
        );
      }

      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.orange,
              icon: Icons.history,
              label: 'Old Invoice',
              content: InvoiceDetailContent(
                data: resolvedOldData,
                oldData: resolvedNewData,
                approvalStatus: status,
                approvalType: type,
                isNewPanel: false,
              ),
            ),
            const SizedBox(height: 16),
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.green,
              icon: Icons.new_releases_outlined,
              label: 'New Invoice',
              content: InvoiceDetailContent(
                data: resolvedNewData,
                oldData: resolvedOldData,
                approvalStatus: status,
                approvalType: type,
                isNewPanel: true,
              ),
            ),
          ],
        ),
      );
    }

    // CASE 0.5: HEARING DATE TABLE - Use rich hearing date detail UI
    if (isHearingDateTable) {
      // DELETE: show old data
      if (type == 'delete') {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.red,
          icon: Icons.delete_outline,
          label: 'Hearing Date Data',
          content: HearingDateDetailContent(
            data: resolvedOldData,
            approvalStatus: status,
            approvalType: type,
          ),
        );
      }

      // INSERT: show new data
      if (type == 'insert' || resolvedOldData.isEmpty) {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.green,
          icon: Icons.add_circle_outline,
          label: 'New Hearing Date',
          content: HearingDateDetailContent(
            data: resolvedNewData,
            approvalStatus: status,
            approvalType: type,
            isNewPanel: true,
          ),
        );
      }

      // UPDATE: side-by-side comparison (scrollable)
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.orange,
              icon: Icons.history,
              label: 'Old Hearing Date',
              content: HearingDateDetailContent(
                data: resolvedOldData,
                oldData:
                    resolvedNewData, // Show what changed from new perspective
                approvalStatus: status,
                approvalType: type,
                isNewPanel: false,
              ),
            ),
            const SizedBox(height: 16),
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.green,
              icon: Icons.new_releases_outlined,
              label: 'New Hearing Date',
              content: HearingDateDetailContent(
                data: resolvedNewData,
                oldData:
                    resolvedOldData, // Show what changed from old perspective
                approvalStatus: status,
                approvalType: type,
                isNewPanel: true,
              ),
            ),
          ],
        ),
      );
    }

    // CASE: Expenses / Recurring Expense Header
    if (isExpensesTable || isRecurringTable) {
      final isRecurring = isRecurringTable;
      if (type == 'delete') {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.red,
          icon: Icons.delete_outline,
          label: 'Expense Data',
          content: ExpenseDetailContent(
            data: resolvedOldData,
            isRecurring: isRecurring,
            showAllFields: true,
          ),
        );
      }
      if (type == 'insert' || resolvedOldData.isEmpty) {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.green,
          icon: Icons.add_circle_outline,
          label: isRecurring ? 'New Recurring Expense' : 'New Expense',
          content: ExpenseDetailContent(
            data: resolvedNewData,
            isRecurring: isRecurring,
          ),
        );
      }
      return SingleChildScrollView(
        child: Column(
          children: [
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.orange,
              icon: Icons.history,
              label: 'Old Data',
              content: ExpenseDetailContent(
                data: resolvedOldData,
                oldData: resolvedNewData,
                isRecurring: isRecurring,
              ),
            ),
            const SizedBox(height: 16),
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.green,
              icon: Icons.new_releases_outlined,
              label: 'New Data',
              content: ExpenseDetailContent(
                data: resolvedNewData,
                oldData: resolvedOldData,
                isRecurring: isRecurring,
              ),
            ),
          ],
        ),
      );
    }

    // CASE: Receipt Payment table
    if (isReceiptPaymentTable) {
      if (type == 'delete') {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.red,
          icon: Icons.delete_outline,
          label: 'Receipt Payment Data',
          content: ReceiptPaymentDetailContent(data: resolvedOldData),
        );
      }
      if (type == 'insert' || resolvedOldData.isEmpty) {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.green,
          icon: Icons.add_circle_outline,
          label: 'New Receipt Payment',
          content: ReceiptPaymentDetailContent(data: resolvedNewData),
        );
      }
      return SingleChildScrollView(
        child: Column(
          children: [
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.orange,
              icon: Icons.history,
              label: 'Old Data',
              content: ReceiptPaymentDetailContent(
                data: resolvedOldData,
                oldData: resolvedNewData,
              ),
            ),
            const SizedBox(height: 16),
            _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.green,
              icon: Icons.new_releases_outlined,
              label: 'New Data',
              content: ReceiptPaymentDetailContent(
                data: resolvedNewData,
                oldData: resolvedOldData,
              ),
            ),
          ],
        ),
      );
    }

    // CASE 1: DELETE (Red Theme, "Data" header, Old Data only)
    if (type == 'delete') {
      return _buildDataPanel(
        context: context,
        theme: theme,
        color: Colors.red,
        icon: Icons.delete_outline,
        label: 'Data',
        content: Wrap(
          spacing: 32,
          runSpacing: 16,
          children: oldEntries.map((entry) {
            return ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 200),
              child: UnconstrainedBox(
                alignment: Alignment.centerLeft,
                child: _buildHorizontalDetailItem(
                  context,
                  _formatKey(entry.key, isOrg: isOrg),
                  entry.value?.toString() ?? 'N/A',
                ),
              ),
            );
          }).toList(),
        ),
      );
    }

    // CASE 2: INSERT (Green Theme, New Data only)
    if (type == 'insert' || resolvedOldData.isEmpty) {
      return _buildDataPanel(
        context: context,
        theme: theme,
        color: Colors.green,
        icon: Icons.add_circle_outline,
        label: 'New Data',
        content: Wrap(
          spacing: 32,
          runSpacing: 16,
          children: newEntries.map((entry) {
            return ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 200),
              child: UnconstrainedBox(
                alignment: Alignment.centerLeft,
                child: _buildHorizontalDetailItem(
                  context,
                  _formatKey(entry.key, isOrg: isOrg),
                  entry.value?.toString() ?? 'N/A',
                ),
              ),
            );
          }).toList(),
        ),
      );
    }

    // CASE 3: UPDATE (Orange/Green Comparison)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.orange,
          icon: Icons.history,
          label: 'Old',
          content: Wrap(
            spacing: 32,
            runSpacing: 16,
            children: oldEntries.map((entry) {
              final newVal = resolvedNewData[entry.key]?.toString();
              final isChanged =
                  newVal != null && newVal != entry.value?.toString();
              return ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 200),
                child: UnconstrainedBox(
                  alignment: Alignment.centerLeft,
                  child: _buildHorizontalDetailItem(
                    context,
                    _formatKey(entry.key, isOrg: isOrg),
                    entry.value?.toString() ?? 'N/A',
                    isChanged: isChanged,
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 16),
        _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.green,
          icon: Icons.new_releases_outlined,
          label: 'New',
          content: Wrap(
            spacing: 32,
            runSpacing: 16,
            children: newEntries.map((entry) {
              final oldVal = resolvedOldData[entry.key]?.toString();
              final isChanged = oldVal != entry.value?.toString();
              return ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 200),
                child: UnconstrainedBox(
                  alignment: Alignment.centerLeft,
                  child: _buildHorizontalDetailItem(
                    context,
                    _formatKey(entry.key, isOrg: isOrg),
                    entry.value?.toString() ?? 'N/A',
                    isChanged: isChanged,
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }
}
