import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:rxdart/rxdart.dart';

import '../../../Global/widgets/custom_textfield.dart';
import '../../../Global/widgets/filter_chip_widget.dart';
import '../../../services/approval_service.dart';
import '../../../services/globals.dart';
import '../../../Global/functions/check_user_manage_any_approval.dart';
import '../Common/approval_card.dart';
import 'approval_details_bottom_sheet.dart';

class GlobalApprovalPhone extends StatefulWidget {
  const GlobalApprovalPhone({super.key});

  @override
  State<GlobalApprovalPhone> createState() => _GlobalApprovalPhoneState();
}

class _GlobalApprovalPhoneState extends State<GlobalApprovalPhone>
    with SingleTickerProviderStateMixin {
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

  late TabController _tabController;
  final Map<String, Stream<List<ApprovalWithUser>>> _streamCache = {};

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
      if (mounted) {
        setState(() => _tabsResolved = true);
      }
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

    // Initialize TabController after tabs are resolved
    final tabCount = (_showReceivedTab ? 1 : 0) + (_showSentTab ? 1 : 0);
    _tabController = TabController(
      length: tabCount,
      vsync: this,
      initialIndex: _isSentTabSelected ? (tabCount - 1) : 0,
    );
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() {
          _selectedApprovalId = null;
          if (_showReceivedTab && _showSentTab) {
            _isSentTabSelected = (_tabController.index == 1);
          } else {
            _isSentTabSelected = _showSentTab;
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchSubject.close();
    _tabController.dispose();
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

  void _openApprovalDetails(ApprovalWithUser approval) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        final colorScheme = Theme.of(context).colorScheme;
        return Container(
          height: MediaQuery.of(context).size.height * 0.85,
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: ApprovalDetailsBottomSheet(
            approval: approval,
            isSentTab: _isSentTabSelected,
            onApprovalAction: () {
              // Refresh will happen automatically via stream
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Global Approvals',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: GestureDetector(
        onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
        behavior: HitTestBehavior.opaque,
        child: _tabsResolved
            ? _buildTabContent(context, theme, colorScheme)
            : const Center(child: CircularProgressIndicator()),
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

    return Column(
      children: [
        // Tab bar (only if both tabs are visible)
        if (tabCount > 1)
          TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            dividerColor: Colors.transparent,
            overlayColor: WidgetStateProperty.all(Colors.transparent),
            labelColor: colorScheme.primary,
            unselectedLabelColor: colorScheme.onSurface.withValues(alpha: 0.6),
            indicatorColor: colorScheme.primary,
            tabs: [
              if (_showReceivedTab) const Tab(text: 'Received Approvals'),
              if (_showSentTab) const Tab(text: 'Sent Approvals'),
            ],
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 12, left: 20, bottom: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _showReceivedTab ? 'Received Approvals' : 'Sent Approvals',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),

        // List area
        Expanded(
          child: tabCount > 1
              ? TabBarView(
                  controller: _tabController,
                  children: [
                    if (_showReceivedTab)
                      _buildApprovalList(onlySentByMe: false),
                    if (_showSentTab) _buildApprovalList(onlySentByMe: true),
                  ],
                )
              : _showReceivedTab
              ? _buildApprovalList(onlySentByMe: false)
              : _buildApprovalList(onlySentByMe: true),
        ),
      ],
    );
  }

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

  void _clearStreamCache() {
    _streamCache.clear();
  }

  // ── Approval list builder ─────────────────────────────────────────────────
  Widget _buildApprovalList({required bool onlySentByMe}) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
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

            return CustomScrollView(
              slivers: [
                // Search + Status Filter
                SliverToBoxAdapter(
                  child: Column(
                    children: [
                      const SizedBox(height: 14),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: CustomTextField(
                          controller: _searchController,
                          hintText: 'Search approvals...',
                          showLeadingIcon: true,
                          leadingIcon: CupertinoIcons.search,
                          fillColor: colorScheme.primary.withValues(
                            alpha: 0.05,
                          ),
                          onChanged: (val) {
                            _clearStreamCache(); // Clear cache when search changes
                          },
                        ),
                      ),
                      const SizedBox(height: 14),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              const SizedBox(width: 20),
                              ..._statusOptions.map((status) {
                                return Row(
                                  children: [
                                    FilterChipWidget(
                                      label: status,
                                      isSelected: _selectedStatus == status,
                                      onTap: () {
                                        setState(() {
                                          _selectedStatus = status;
                                          _clearStreamCache(); // Clear cache to get fresh stream
                                        });
                                      },
                                    ),
                                    const SizedBox(width: 2),
                                  ],
                                );
                              }),
                              const SizedBox(width: 20),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),

                // Approval List or Empty State
                if (items.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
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
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final item = items[index];
                        final approval = item.approval;
                        final userName = item.actionByUser?.name ?? 'Unknown';
                        final tabName = approval.relatedTableName ?? 'General';

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: ApprovalCard(
                            title: approval.description ?? 'Approval Request',
                            requesterName: userName,
                            requesterTerminated:
                                item.actionByUser?.terminated ?? false,
                            date: _formatDate(approval.createdAt),
                            status: approval.status ?? 'Pending',
                            type: _mapType(approval.approvalType),
                            tabName: tabName,
                            isSelected: approval.id == _selectedApprovalId,
                            onTap: () {
                              setState(() {
                                _selectedApprovalId = approval.id;
                              });
                              _openApprovalDetails(item);
                            },
                          ),
                        );
                      }, childCount: items.length),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
