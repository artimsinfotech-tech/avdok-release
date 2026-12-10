import 'dart:convert';
import 'package:avdok/Global/functions/check_user_manage_any_approval.dart';
import 'package:avdok/Global/widgets/custom_dropdown.dart';
import 'package:avdok/Global/widgets/custom_textfield.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/approval_card.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/approval_stat_card.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/case_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/client_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/hearing_date_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/invoice_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/expense_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/receipt_payment_detail_content.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/Functions/uuid_resolver.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Common/Functions/approval_action_handler.dart';
import 'package:avdok/services/approval_service.dart';
import 'package:avdok/services/globals.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';

class GlobalApprovalWeb extends StatefulWidget {
  const GlobalApprovalWeb({super.key});

  @override
  State<GlobalApprovalWeb> createState() => _GlobalApprovalWebState();
}

class _GlobalApprovalWebState extends State<GlobalApprovalWeb> {
  final TextEditingController _searchController = TextEditingController();
  final BehaviorSubject<String> _searchSubject = BehaviorSubject<String>.seeded(
    '',
  );
  String _selectedStatus = 'Pending';
  String? _selectedApprovalId;

  final List<String> _statusOptions = ['Pending', 'Approved', 'Denied'];

  // Tab visibility flags — resolved once on init
  bool _showReceivedTab = false;
  bool _showSentTab = true;
  bool _isSentTabSelected = false;
  bool _tabsResolved = false;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      _searchSubject.add(_searchController.text);
    });
    _resolveTabVisibility();
  }

  Future<void> _resolveTabVisibility() async {
    final user = Globals.userDetails;
    if (user == null) {
      if (mounted) setState(() => _tabsResolved = true);
      return;
    }

    final isAdmin = user.admin == true || user.adminAdvocate == true;

    if (isAdmin) {
      // Admin: only Received Approvals tab, Sent tab is hidden
      if (mounted) {
        setState(() {
          _showReceivedTab = true;
          _showSentTab = false;
          _isSentTabSelected = false;
          _tabsResolved = true;
        });
      }
      return;
    }

    // Employee: check if they manage any approval tab (via emp_id then dsg_id priority)
    final canManage = await checkCanUserManageAnyApproval();
    if (mounted) {
      setState(() {
        _showReceivedTab = canManage;
        _showSentTab = true;
        // If they can't manage approvals, only the Sent tab shows, so it's selected.
        // Otherwise, Received starts as the first tab (index 0).
        _isSentTabSelected = !canManage;
        _tabsResolved = true;
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchSubject.close();
    super.dispose();
  }

  String _formatDate(DateTime? date) {
    if (date == null) return '';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 100, vertical: 50),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.1),
                blurRadius: 10,
                spreadRadius: 2,
              ),
            ],
          ),
          child: _tabsResolved
              ? _buildTabContent(context, theme, colorScheme)
              : const Center(child: CircularProgressIndicator()),
        ),
      ),
    );
  }

  Widget _buildTabContent(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final tabCount = (_showReceivedTab ? 1 : 0) + (_showSentTab ? 1 : 0);

    if (tabCount == 0) {
      return Center(
        child: Text(
          'You do not have access to any approvals.',
          style: theme.textTheme.titleMedium?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.5),
          ),
        ),
      );
    }

    return DefaultTabController(
      length: tabCount,
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.only(
              left: 24,
              right: 16,
              top: 16,
              bottom: 16,
            ),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: colorScheme.outline.withValues(alpha: 0.8),
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.approval_rounded,
                      size: 28,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'Global Approvals',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(CupertinoIcons.clear),
                  tooltip: 'Close',
                ),
              ],
            ),
          ),

          // Main Content - Two Columns
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Left Sidebar
                  Expanded(
                    flex: 1,
                    child: Container(
                      decoration: BoxDecoration(
                        color: colorScheme.outline.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: colorScheme.outline.withValues(alpha: 0.8),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Tab bar (only if both tabs are visible)
                          if (tabCount > 1)
                            Padding(
                              padding: const EdgeInsets.only(
                                top: 8,
                                left: 16,
                                right: 16,
                              ),
                              child: TabBar(
                                isScrollable: true,
                                tabAlignment: TabAlignment.start,
                                dividerColor: Colors.transparent,
                                overlayColor: WidgetStateProperty.all(
                                  Colors.transparent,
                                ),
                                labelColor: colorScheme.primary,
                                unselectedLabelColor: colorScheme.onSurface
                                    .withValues(alpha: 0.6),
                                indicatorColor: colorScheme.primary,
                                tabs: [
                                  if (_showReceivedTab)
                                    const Tab(text: 'Received Approvals'),
                                  if (_showSentTab)
                                    const Tab(text: 'Sent Approvals'),
                                ],
                                onTap: (index) {
                                  setState(() {
                                    _selectedApprovalId = null;
                                    if (_showReceivedTab && _showSentTab) {
                                      _isSentTabSelected = (index == 1);
                                    } else {
                                      _isSentTabSelected = _showSentTab;
                                    }
                                  });
                                },
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.only(
                                top: 12,
                                left: 20,
                                bottom: 4,
                              ),
                              child: Text(
                                _showReceivedTab
                                    ? 'Received Approvals'
                                    : 'Sent Approvals',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: colorScheme.primary,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),

                          // Search + Status Filter
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                Expanded(
                                  child: CustomTextField(
                                    controller: _searchController,
                                    hintText: 'Search approvals...',
                                    showLeadingIcon: true,
                                    leadingIcon: CupertinoIcons.search,
                                    fillColor: colorScheme.primary.withValues(
                                      alpha: 0.05,
                                    ),
                                    onChanged: (val) {},
                                  ),
                                ),
                                const SizedBox(width: 12),
                                SizedBox(
                                  width: 130,
                                  child: CustomDropdown<String>(
                                    value: _selectedStatus,
                                    hintText: 'Status',
                                    items: _statusOptions
                                        .map(
                                          (e) => DropdownMenuItem(
                                            value: e,
                                            child: Text(e),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: (val) {
                                      if (val != null) {
                                        setState(() {
                                          _selectedStatus = val;
                                          // Clear cache so loader shows on status switch
                                          _streamCache.clear();
                                        });
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // List area
                          Expanded(
                            child: tabCount > 1
                                ? TabBarView(
                                    children: [
                                      if (_showReceivedTab)
                                        _buildApprovalList(onlySentByMe: false),
                                      if (_showSentTab)
                                        _buildApprovalList(onlySentByMe: true),
                                    ],
                                  )
                                : _showReceivedTab
                                ? _buildApprovalList(onlySentByMe: false)
                                : _buildApprovalList(onlySentByMe: true),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(width: 18),

                  // Right Detail Column
                  Expanded(
                    flex: 2,
                    child: Container(
                      decoration: BoxDecoration(
                        color: colorScheme.outline.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: colorScheme.outline.withValues(alpha: 0.8),
                        ),
                      ),
                      child: _selectedApprovalId == null
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    CupertinoIcons.doc_text_search,
                                    size: 64,
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.3,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'Select an approval to see details.',
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          color: colorScheme.onSurface
                                              .withValues(alpha: 0.5),
                                        ),
                                  ),
                                ],
                              ),
                            )
                          : StreamBuilder<List<ApprovalWithUser>>(
                              stream: _getCachedStream(
                                _selectedStatus,
                                _searchSubject.value,
                                _isSentTabSelected,
                              ),
                              builder: (context, snapshot) {
                                if (snapshot.connectionState ==
                                        ConnectionState.waiting &&
                                    !snapshot.hasData) {
                                  return const Center(
                                    child: CircularProgressIndicator(),
                                  );
                                }

                                final approval = snapshot.data
                                    ?.firstWhereOrNull(
                                      (e) =>
                                          e.approval.id == _selectedApprovalId,
                                    );

                                if (approval == null) {
                                  return const Center(
                                    child: Text('Approval detail not found'),
                                  );
                                }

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
                                            color: colorScheme.outline
                                                .withValues(alpha: 0.8),
                                          ),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Row(
                                            children: [
                                              Icon(
                                                Icons.info_outline,
                                                color: colorScheme.primary,
                                                size: 24,
                                              ),
                                              const SizedBox(width: 12),
                                              Text(
                                                'Approval Details',
                                                style: theme
                                                    .textTheme
                                                    .titleLarge
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                              ),
                                            ],
                                          ),
                                          _buildApprovalTags(
                                            context,
                                            _mapType(
                                              approval.approval.approvalType,
                                            ),
                                            approval
                                                    .approval
                                                    .relatedTableName ??
                                                'General',
                                          ),
                                        ],
                                      ),
                                    ),

                                    // Detail Body
                                    Expanded(
                                      child: SingleChildScrollView(
                                        padding: const EdgeInsets.all(24),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            // Stat Cards Row
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: ApprovalStatCard(
                                                    label: 'Status',
                                                    count:
                                                        approval
                                                            .approval
                                                            .status ??
                                                        'N/A',
                                                    icon: _getStatusIcon(
                                                      approval.approval.status,
                                                    ),
                                                    color: _getStatusColor(
                                                      approval.approval.status,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 16),
                                                Expanded(
                                                  child: ApprovalStatCard(
                                                    label: 'Requested By',
                                                    count:
                                                        approval
                                                            .actionByUser
                                                            ?.name ??
                                                        'N/A',
                                                    icon: Icons.person_outline,
                                                    color:
                                                        colorScheme.secondary,
                                                  ),
                                                ),
                                                const SizedBox(width: 16),
                                                Expanded(
                                                  child: ApprovalStatCard(
                                                    label: 'Requested At',
                                                    count: _formatDate(
                                                      approval
                                                          .approval
                                                          .createdAt,
                                                    ),
                                                    icon: Icons
                                                        .calendar_today_outlined,
                                                    color: colorScheme.tertiary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            if (approval
                                                    .actionByUser
                                                    ?.terminated ??
                                                false) ...[
                                              const SizedBox(height: 12),
                                              const Align(
                                                alignment: Alignment.centerLeft,
                                                child: TerminatedRequesterTag(
                                                  label:
                                                      'Requested by a terminated user',
                                                ),
                                              ),
                                            ],

                                            // Process Details (Approved/Denied Info)
                                            if (approval.approval.status
                                                    ?.toLowerCase() !=
                                                'pending') ...[
                                              const SizedBox(height: 16),
                                              Row(
                                                children: [
                                                  if (approval.approval.status
                                                          ?.toLowerCase() ==
                                                      'approved') ...[
                                                    Expanded(
                                                      child: ApprovalStatCard(
                                                        label: 'Approved By',
                                                        count:
                                                            approval
                                                                .approvedByUser
                                                                ?.name ??
                                                            'N/A',
                                                        icon: Icons
                                                            .check_circle_outline,
                                                        color: Colors.green,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 16),
                                                    Expanded(
                                                      child: ApprovalStatCard(
                                                        label: 'Approved At',
                                                        count: _formatDate(
                                                          approval
                                                              .approval
                                                              .approvedDate,
                                                        ),
                                                        icon: Icons
                                                            .calendar_today_outlined,
                                                        color: Colors.green,
                                                      ),
                                                    ),
                                                  ],
                                                  if (approval.approval.status
                                                          ?.toLowerCase() ==
                                                      'denied') ...[
                                                    Expanded(
                                                      child: ApprovalStatCard(
                                                        label: 'Denied By',
                                                        count:
                                                            approval
                                                                .deniedByUser
                                                                ?.name ??
                                                            'N/A',
                                                        icon: Icons
                                                            .cancel_outlined,
                                                        color:
                                                            colorScheme.error,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 16),
                                                    Expanded(
                                                      child: ApprovalStatCard(
                                                        label: 'Denied At',
                                                        count: _formatDate(
                                                          approval
                                                              .approval
                                                              .deniedDate,
                                                        ),
                                                        icon: Icons
                                                            .calendar_today_outlined,
                                                        color:
                                                            colorScheme.error,
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                              if (approval.approval.status
                                                          ?.toLowerCase() ==
                                                      'denied' &&
                                                  approval
                                                          .approval
                                                          .deniedReason !=
                                                      null &&
                                                  approval
                                                      .approval
                                                      .deniedReason!
                                                      .isNotEmpty) ...[
                                                const SizedBox(height: 16),
                                                Container(
                                                  width: double.infinity,
                                                  padding: const EdgeInsets.all(
                                                    12,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: colorScheme
                                                        .errorContainer
                                                        .withValues(
                                                          alpha: 0.15,
                                                        ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          8,
                                                        ),
                                                    border: Border.all(
                                                      color: colorScheme.error
                                                          .withValues(
                                                            alpha: 0.2,
                                                          ),
                                                    ),
                                                  ),
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        'Denial Reason:',
                                                        style: theme
                                                            .textTheme
                                                            .labelMedium
                                                            ?.copyWith(
                                                              color: colorScheme
                                                                  .error,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                            ),
                                                      ),
                                                      const SizedBox(height: 4),
                                                      Text(
                                                        approval
                                                            .approval
                                                            .deniedReason!,
                                                        style: theme
                                                            .textTheme
                                                            .bodyMedium,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ],
                                            const SizedBox(height: 24),

                                            // Data Comparison Panel
                                            if ((approval.approval.newData !=
                                                        null &&
                                                    approval
                                                        .approval
                                                        .newData!
                                                        .isNotEmpty) ||
                                                (approval.approval.oldData !=
                                                        null &&
                                                    approval
                                                        .approval
                                                        .oldData!
                                                        .isNotEmpty))
                                              FutureBuilder<
                                                Map<
                                                  String,
                                                  Map<String, dynamic>
                                                >
                                              >(
                                                future:
                                                    _resolveUuidsInApprovalData(
                                                      approval,
                                                    ),
                                                builder: (context, snapshot) {
                                                  if (snapshot
                                                          .connectionState ==
                                                      ConnectionState.waiting) {
                                                    return const Center(
                                                      child: Padding(
                                                        padding: EdgeInsets.all(
                                                          32,
                                                        ),
                                                        child:
                                                            CircularProgressIndicator(),
                                                      ),
                                                    );
                                                  }

                                                  if (snapshot.hasError) {
                                                    return Container(
                                                      padding:
                                                          const EdgeInsets.all(
                                                            12,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: colorScheme
                                                            .errorContainer,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              8,
                                                            ),
                                                      ),
                                                      child: Text(
                                                        'Error resolving data: ${snapshot.error}',
                                                        style: TextStyle(
                                                          color: colorScheme
                                                              .onErrorContainer,
                                                        ),
                                                      ),
                                                    );
                                                  }

                                                  final resolvedData =
                                                      snapshot.data;
                                                  if (resolvedData == null) {
                                                    return const SizedBox.shrink();
                                                  }

                                                  final resolvedNewData =
                                                      resolvedData['newData'] ??
                                                      {};
                                                  final resolvedOldData =
                                                      resolvedData['oldData'] ??
                                                      {};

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

                                            if ((approval.approval.newData ==
                                                        null ||
                                                    approval
                                                        .approval
                                                        .newData!
                                                        .isEmpty) &&
                                                (approval.approval.oldData ==
                                                        null ||
                                                    approval
                                                        .approval
                                                        .oldData!
                                                        .isEmpty))
                                              Center(
                                                child: Padding(
                                                  padding: const EdgeInsets.all(
                                                    32,
                                                  ),
                                                  child: Text(
                                                    'No data associated with this request',
                                                    style: TextStyle(
                                                      color: colorScheme
                                                          .onSurfaceVariant,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),

                                    // Approve / Deny footer
                                    if (approval.approval.status == 'Pending' &&
                                        !_isSentTabSelected)
                                      Container(
                                        padding: const EdgeInsets.all(24),
                                        decoration: BoxDecoration(
                                          borderRadius: const BorderRadius.only(
                                            bottomLeft: Radius.circular(16),
                                            bottomRight: Radius.circular(16),
                                          ),
                                          border: Border(
                                            top: BorderSide(
                                              color: colorScheme.outline
                                                  .withValues(alpha: 0.8),
                                            ),
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: SizedBox(
                                                height: 32,
                                                child: ElevatedButton.icon(
                                                  onPressed: () =>
                                                      _handleApprove(approval),
                                                  icon: const Icon(
                                                    Icons.check_circle_outline,
                                                    size: 16,
                                                  ),
                                                  label: const Text(
                                                    'Approve',
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                  style:
                                                      ElevatedButton.styleFrom(
                                                        backgroundColor: Colors
                                                            .green
                                                            .withValues(
                                                              alpha: 0.1,
                                                            ),
                                                        foregroundColor:
                                                            Colors.green,
                                                        elevation: 0,
                                                        shadowColor:
                                                            Colors.transparent,
                                                        side: const BorderSide(
                                                          color: Colors.green,
                                                        ),
                                                        shape: RoundedRectangleBorder(
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                8,
                                                              ),
                                                        ),
                                                      ).copyWith(
                                                        mouseCursor:
                                                            WidgetStateProperty.all(
                                                              SystemMouseCursors
                                                                  .click,
                                                            ),
                                                      ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: SizedBox(
                                                height: 32,
                                                child: ElevatedButton.icon(
                                                  onPressed: () =>
                                                      _handleDeny(approval),
                                                  icon: const Icon(
                                                    Icons.cancel_outlined,
                                                    size: 16,
                                                  ),
                                                  label: const Text(
                                                    'Deny',
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                    ),
                                                  ),
                                                  style:
                                                      ElevatedButton.styleFrom(
                                                        backgroundColor: Colors
                                                            .red
                                                            .withValues(
                                                              alpha: 0.1,
                                                            ),
                                                        foregroundColor:
                                                            Colors.red,
                                                        elevation: 0,
                                                        shadowColor:
                                                            Colors.transparent,
                                                        side: const BorderSide(
                                                          color: Colors.red,
                                                        ),
                                                        shape: RoundedRectangleBorder(
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                8,
                                                              ),
                                                        ),
                                                      ).copyWith(
                                                        mouseCursor:
                                                            WidgetStateProperty.all(
                                                              SystemMouseCursors
                                                                  .click,
                                                            ),
                                                      ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                );
                              },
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
  }

  // ── Helper: builds a coloured Old/New data panel ─────────────────────────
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

  // ── Stream cache ──────────────────────────────────────────────────────────
  final Map<String, Stream<List<ApprovalWithUser>>> _streamCache = {};

  Stream<List<ApprovalWithUser>> _getCachedStream(
    String? status,
    String search,
    bool onlySentByMe,
  ) {
    final key = '${status}_${search}_$onlySentByMe';
    if (!_streamCache.containsKey(key)) {
      _streamCache[key] = ApprovalService.watchApprovals(
        status: status,
        searchQuery: search.isEmpty ? null : search,
        onlySentByMe: onlySentByMe,
      ).shareValue();
    }
    return _streamCache[key]!;
  }

  // ── Approval list builder ─────────────────────────────────────────────────
  Widget _buildApprovalList({required bool onlySentByMe}) {
    final colorScheme = Theme.of(context).colorScheme;
    return StreamBuilder<String>(
      stream: _searchSubject.stream,
      builder: (context, searchSnapshot) {
        final currentSearch = searchSnapshot.data ?? '';
        return StreamBuilder<List<ApprovalWithUser>>(
          stream: _getCachedStream(
            _selectedStatus,
            currentSearch,
            onlySentByMe,
          ),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }

            final items = snapshot.data ?? [];

            if (items.isNotEmpty &&
                (_selectedApprovalId == null ||
                    !items.any((e) => e.approval.id == _selectedApprovalId))) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  setState(() {
                    _selectedApprovalId = items.first.approval.id;
                  });
                }
              });
            } else if (items.isEmpty && _selectedApprovalId != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  setState(() {
                    _selectedApprovalId = null;
                  });
                }
              });
            }

            if (items.isEmpty) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.doc_plaintext,
                      size: 48,
                      color: colorScheme.onSurface.withValues(alpha: 0.3),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'No approvals found',
                      style: TextStyle(
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              );
            }

            return ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return ApprovalCard(
                  key: ValueKey(item.approval.id),
                  title: item.approval.description ?? 'No Title',
                  requesterName: item.actionByUser?.name ?? 'Unknown',
                  requesterTerminated: item.actionByUser?.terminated ?? false,
                  date: _formatDate(item.approval.createdAt),
                  status: item.approval.status ?? 'Pending',
                  type: _mapType(item.approval.approvalType),
                  tabName: item.approval.relatedTableName ?? 'General',
                  isSelected: _selectedApprovalId == item.approval.id,
                  onTap: () =>
                      setState(() => _selectedApprovalId = item.approval.id),
                );
              },
            );
          },
        );
      },
    );
  }

  // ── Detail item widget ────────────────────────────────────────────────────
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
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (isChanged) ...[
                const SizedBox(width: 4),
                Icon(Icons.circle, size: 6, color: theme.colorScheme.primary),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: isChanged ? FontWeight.w600 : FontWeight.w500,
              color: theme.colorScheme.onSurface,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
        ],
      ),
    );
  }

  // ── Type + table tags ─────────────────────────────────────────────────────
  Widget _buildApprovalTags(
    BuildContext context,
    ApprovalType type,
    String tabName,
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
          (tabName.toLowerCase() == 'recurring_expense_header')
              ? 'RECURRING EXPENSE'
              : tabName.toUpperCase().replaceAll('_', ' '),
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

  // ── Utilities ────────────────────────────────────────────────────────────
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
        .split('_')
        .map(
          (word) => word.isNotEmpty
              ? '${word[0].toUpperCase()}${word.substring(1)}'
              : '',
        )
        .join(' ');
  }

  Color _getStatusColor(String? status) {
    final colorScheme = Theme.of(context).colorScheme;
    if (status?.toLowerCase() == 'pending') return Colors.orange;
    if (status?.toLowerCase() == 'approved') return Colors.green;
    return colorScheme.error;
  }

  IconData _getStatusIcon(String? status) {
    if (status?.toLowerCase() == 'pending') {
      return Icons.pending_actions_outlined;
    }
    if (status?.toLowerCase() == 'approved') {
      return Icons.check_circle_outline;
    }
    return Icons.cancel_outlined;
  }

  // ── Logic: Approve Request ────────────────────────────────────────────────
  Future<void> _handleApprove(ApprovalWithUser approval) async {
    if (!mounted) return;

    final success = await ApprovalActionHandler.handleApprove(
      context: context,
      approval: approval,
      onSuccess: () {
        if (mounted) {
          setState(() {
            _selectedApprovalId = null;
          });
        }
      },
      onClose: null, // Web version doesn't need to close bottom sheet
    );

    // If the operation failed or was cancelled, no additional action needed
    // since we didn't pop any sheet
    debugPrint('Approval handled, success: $success');
  }

  // ── Logic: Deny Request ───────────────────────────────────────────────────
  Future<void> _handleDeny(ApprovalWithUser approval) async {
    if (!mounted) return;

    final success = await ApprovalActionHandler.handleDeny(
      context: context,
      approval: approval,
      onSuccess: () {
        if (mounted) {
          setState(() {
            _selectedApprovalId = null;
          });
        }
      },
      onClose: null, // Web version doesn't need to close bottom sheet
    );

    // If the operation failed or was cancelled, no additional action needed
    // since we didn't pop any sheet
    debugPrint('Denial handled, success: $success');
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
    // Strip outer braces
    var content = raw.trim();
    if (content.startsWith('{')) content = content.substring(1);
    if (content.endsWith('}')) {
      content = content.substring(0, content.length - 1);
    }
    content = content.trim();
    if (content.isEmpty) return result;

    // Split by comma, but respect nested structures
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

      // Clean key quotes
      if (key.startsWith("'") && key.endsWith("'")) {
        key = key.substring(1, key.length - 1);
      } else if (key.startsWith('"') && key.endsWith('"')) {
        key = key.substring(1, key.length - 1);
      }

      // Clean value quotes
      if (value.startsWith("'") && value.endsWith("'")) {
        value = value.substring(1, value.length - 1);
      } else if (value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1);
      }

      // Handle null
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
    // CASE: Clients table — use rich client-specific UI
    if (isClientsTable) {
      final type = (approval.approval.approvalType ?? '').toLowerCase();

      // DELETE: show old data in red panel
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

      // INSERT: show new data in green panel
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

      // UPDATE: side-by-side comparison
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.orange,
              icon: Icons.history,
              label: 'Old Client Data',
              content: ClientDetailContent(
                data: resolvedOldData,
                oldData:
                    resolvedNewData, // Show what changed from new perspective
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _buildDataPanel(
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
          ),
        ],
      );
    }

    // CASE: Cases table — use rich case-specific UI
    if (isCasesTable) {
      final type = (approval.approval.approvalType ?? '').toLowerCase();
      final status = approval.approval.status ?? '';

      // DELETE: show old data in red panel
      if (type == 'delete') {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.red,
          icon: Icons.delete_outline,
          label: 'Data',
          content: CaseDetailContent(
            data: resolvedOldData,
            approvalStatus: status,
            approvalType: type,
          ),
        );
      }

      // INSERT: show new data in green panel
      if (type == 'insert' || resolvedOldData.isEmpty) {
        return _buildDataPanel(
          context: context,
          theme: theme,
          color: Colors.green,
          icon: Icons.add_circle_outline,
          label: 'New Data',
          content: CaseDetailContent(
            data: resolvedNewData,
            approvalStatus: status,
            approvalType: type,
            isNewPanel: true,
          ),
        );
      }

      // UPDATE: side-by-side comparison
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.orange,
              icon: Icons.history,
              label: 'Old',
              content: CaseDetailContent(
                data: resolvedOldData,
                oldData:
                    resolvedNewData, // Show what changed from new perspective
                approvalStatus: status,
                approvalType: type,
                isNewPanel: false,
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.green,
              icon: Icons.new_releases_outlined,
              label: 'New',
              content: CaseDetailContent(
                data: resolvedNewData,
                oldData: resolvedOldData,
                approvalStatus: status,
                approvalType: type,
                isNewPanel: true,
              ),
            ),
          ),
        ],
      );
    }

    // CASE: Invoice table — use rich invoice-specific UI
    if (isInvoiceTable) {
      final type = (approval.approval.approvalType ?? '').toLowerCase();
      final status = approval.approval.status ?? '';

      // DELETE: show old data in red panel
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

      // INSERT: show new data in green panel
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

      // UPDATE: side-by-side comparison
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _buildDataPanel(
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
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _buildDataPanel(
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
          ),
        ],
      );
    }

    // CASE: Hearing Date table — use rich hearing date-specific UI
    if (isHearingDateTable) {
      final type = (approval.approval.approvalType ?? '').toLowerCase();
      final status = approval.approval.status ?? '';

      // DELETE: show old data in red panel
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

      // INSERT: show new data in green panel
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

      // UPDATE: side-by-side comparison
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _buildDataPanel(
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
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _buildDataPanel(
              context: context,
              theme: theme,
              color: Colors.green,
              icon: Icons.new_releases_outlined,
              label: 'New Hearing Date',
              content: HearingDateDetailContent(
                data: resolvedNewData,
                oldData: resolvedOldData,
                approvalStatus: status,
                approvalType: type,
                isNewPanel: true,
              ),
            ),
          ),
        ],
      );
    }

    // CASE: Expenses table
    if (isExpensesTable || isRecurringTable) {
      final type = (approval.approval.approvalType ?? '').toLowerCase();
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

      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _buildDataPanel(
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
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _buildDataPanel(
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
          ),
        ],
      );
    }

    // CASE: Receipt Payment table
    if (isReceiptPaymentTable) {
      final type = (approval.approval.approvalType ?? '').toLowerCase();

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

      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _buildDataPanel(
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
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _buildDataPanel(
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
          ),
        ],
      );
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
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _buildDataPanel(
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
        ),
        const SizedBox(width: 16),
        Expanded(
          child: _buildDataPanel(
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
        ),
      ],
    );
  }
}

extension IterableExtension<T> on Iterable<T> {
  T? firstWhereOrNull(bool Function(T) test) {
    for (var element in this) {
      if (test(element)) return element;
    }
    return null;
  }
}
