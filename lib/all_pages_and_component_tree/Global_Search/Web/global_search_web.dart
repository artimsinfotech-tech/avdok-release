import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:rxdart/rxdart.dart';

import '../../../Global/Constants/tab_bar_values.dart';
import '../../../Global/functions/home_tab_request.dart';
import '../../../Global/functions/user_permission.dart';
import '../../../services/globals.dart';
import '../../Reports/Common/gst_report_heads.dart';
import '../../Reports/Common/report_heads.dart';
import '../Function/global_search_data.dart';

/// One row of the global search list: a section, a report / sub-tab inside a
/// section, or a record found in the database.
class SearchResult {
  /// "Parent > Child" path shown before [title]; empty for top-level rows.
  final String parentPath;
  final String title;

  /// Second line, used by record rows.
  final String? subtitle;
  final IconData? icon;

  /// Opens the row. Called after the dialog has decided to close.
  final VoidCallback open;

  const SearchResult({
    required this.parentPath,
    required this.title,
    required this.open,
    this.subtitle,
    this.icon,
  });

  bool get isRecord => subtitle != null;
}

class GlobalSearchWeb extends StatefulWidget {
  const GlobalSearchWeb({super.key});

  @override
  State<GlobalSearchWeb> createState() => _GlobalSearchWebState();
}

class _GlobalSearchWebState extends State<GlobalSearchWeb> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final FocusNode _keyboardFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final GlobalSearchData _data = GlobalSearchData();

  String? _previousQuery;

  /// Section / report rows matching the query (no database reads).
  List<SearchResult> _navItems = [];

  /// Record rows for the current query, from [_data].
  List<SearchResult> _recordItems = [];

  List<SearchResult> _filteredItems = [];
  int _selectedIndex = 0;
  static const double _itemHeight = 45.0;
  static const double _recordItemHeight = 58.0;

  /// Wait this long after the last keystroke before querying the database.
  static const Duration _debounce = Duration(milliseconds: 250);
  Timer? _debounceTimer;

  /// Bumped for every record search, so a slow, stale result is dropped.
  int _searchGeneration = 0;
  bool _isSearchingRecords = false;
  bool _closing = false;

  /// Partial sync: older cases are being looked up on the server.
  bool _searchingOlderCases = false;

  /// Shown under the results when older cases could not be searched.
  String? _olderCasesNote;

  late Set<String> _visibleIds;
  StreamSubscription? _permissionSub;

  Set<String> _computeInitialVisibleIds() {
    final user = Globals.userDetails;
    if (user == null) return {};

    final dsgId = user.designationId;
    if (dsgId == null) {
      if (user.admin == true || user.adminAdvocate == true) {
        return tabBarValues.map((t) => t.id).toSet();
      }
      return tabBarValues.where((t) => !t.showInPermission).map((t) => t.id).toSet();
    }
    return tabBarValues.where((t) => !t.showInPermission).map((t) => t.id).toSet();
  }

  @override
  void initState() {
    super.initState();
    _visibleIds = _computeInitialVisibleIds();

    _permissionSub = Rx.combineLatest2(
      watchVisibleTabIds(),
      watchManagesApprovalIds(),
      (visible, managed) => visible,
    ).listen((ids) {
      if (mounted) {
        _visibleIds = ids;
        // "View all" / task rights may have changed with the tab rights.
        _data.resetScope();
        _onSearchChanged(force: true);
      }
    });

    _searchController.addListener(() => _onSearchChanged());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchFocusNode.requestFocus();
      _onSearchChanged(force: true);
    });
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _permissionSub?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _keyboardFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  bool get _isAdmin =>
      Globals.userDetails?.admin == true ||
      Globals.userDetails?.adminAdvocate == true;

  void _onSearchChanged({bool force = false}) {
    final query = _searchController.text.trim().toLowerCase();

    if (!force && _previousQuery != null && query == _previousQuery) return;
    final queryChanged = query != _previousQuery;
    _previousQuery = query;

    _navItems = _buildNavItems(query);

    // Records: only while the user is searching, and never on every keystroke.
    _debounceTimer?.cancel();
    _searchingOlderCases = false;
    _olderCasesNote = null;
    if (query.length < GlobalSearchData.minQueryLength) {
      _searchGeneration++;
      _recordItems = [];
      _isSearchingRecords = false;
    } else {
      if (queryChanged) _recordItems = [];
      _isSearchingRecords = true;
      _debounceTimer = Timer(_debounce, () => _searchRecords(query));
    }

    _applyResults(resetSelection: true);
  }

  Future<void> _searchRecords(String query) async {
    final generation = ++_searchGeneration;
    bool current() => mounted && generation == _searchGeneration;

    // 1. What is on this device, straight away.
    final checkOlder =
        _visibleIds.contains('cases') && !await _data.allCasesLocal();
    if (!current()) return;
    _searchingOlderCases = checkOlder;
    _olderCasesNote = null;
    await _showLocalHits(query, generation);
    if (!checkOlder || !current()) return;

    // 2. Partial sync: older cases are not all on this device. Ask the
    // server (it stores the matches locally), then search again.
    List<String>? older;
    try {
      older = await _data.searchOlderCases(query, _visibleIds);
    } catch (e) {
      debugPrint('GlobalSearch: older case search failed: $e');
    }
    if (!current()) return;
    _searchingOlderCases = false;
    if (older == null) {
      _olderCasesNote = Globals.internet.value
          ? 'Older cases could not be searched right now.'
          : 'Offline: older cases not on this device are not included.';
    }
    if (older != null && older.isNotEmpty) {
      await _showLocalHits(query, generation);
    } else {
      _applyResults(resetSelection: false);
    }
  }

  Future<void> _showLocalHits(String query, int generation) async {
    List<GlobalSearchHit> hits;
    try {
      hits = await _data.search(query, _visibleIds);
    } catch (e) {
      debugPrint('GlobalSearch: record search failed: $e');
      hits = const [];
    }
    if (!mounted || generation != _searchGeneration) return;

    _recordItems = [for (final hit in hits) _recordResult(hit)];
    _isSearchingRecords = false;
    // Keep the highlighted row if the user already moved onto a section row.
    _applyResults(resetSelection: false);
  }

  void _applyResults({required bool resetSelection}) {
    setState(() {
      _filteredItems = [..._navItems, ..._recordItems];
      if (resetSelection || _selectedIndex >= _filteredItems.length) {
        _selectedIndex = 0;
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
      }
    });
  }

  // ── Section rows ──────────────────────────────────────────────────────────

  List<SearchResult> _buildNavItems(String query) {
    final isAdmin = _isAdmin;
    final candidates = <SideNavBarConstant>[];

    // Determine which tabs should be candidates based on the sidebar's order.
    final rootItems = tabBarValues.where(
      (t) =>
          !t.isSubTab &&
          t.showInSideBar &&
          _visibleIds.contains(t.id) &&
          !(isAdmin && t.id == 'my_hr'),
    );
    for (final root in rootItems) {
      _collectLeafItems(root, candidates, isAdmin: isAdmin);
    }

    final results = <SearchResult>[];
    for (final item in candidates) {
      final parentPath = _getFullParentPath(item.parentId);
      final fullName =
          parentPath.isEmpty ? item.name : '$parentPath > ${item.name}';
      if (fullName.toLowerCase().contains(query)) {
        results.add(
          SearchResult(
            parentPath: parentPath,
            title: item.name,
            icon: item.icon,
            open: () => selectedTabId.value = item.id,
          ),
        );
      }

      // Options inside a section are only listed while searching.
      if (query.isEmpty) continue;
      if (item.id == 'calendar') {
        results.addAll(_calendarSubTabItems(item, query));
      } else if (item.id == 'accounts_reports') {
        results.addAll(_reportItems(item, query));
      }
    }
    return results;
  }

  void _collectLeafItems(
    SideNavBarConstant parent,
    List<SideNavBarConstant> results, {
    bool isAdmin = false,
  }) {
    final visibleChildren = tabBarValues.where(
      (c) =>
          c.parentId == parent.id &&
          _visibleIds.contains(c.id) &&
          !(isAdmin && c.id == 'my_hr'),
    ).toList();

    if (visibleChildren.isEmpty) {
      results.add(parent);
    } else {
      final sidebarChildren = visibleChildren.where((c) => c.showInSideBar).toList();
      if (sidebarChildren.isEmpty) {
        results.add(parent);
      } else {
        for (final child in sidebarChildren) {
          _collectLeafItems(child, results);
        }
      }
    }
  }

  /// Calendar › Hearing Date / Appointments open that sub-tab on today.
  List<SearchResult> _calendarSubTabItems(
    SideNavBarConstant calendar,
    String query,
  ) {
    return [
      for (final sub in tabBarValues)
        if (sub.parentId == calendar.id &&
            _visibleIds.contains(sub.id) &&
            '${calendar.name} > ${sub.name}'.toLowerCase().contains(query))
          SearchResult(
            parentPath: calendar.name,
            title: sub.name,
            icon: sub.icon,
            open: () {
              selectedTabId.value = calendar.id;
              CalendarFocusRequest.request(
                openHearingsTab: sub.id == 'calender_hearing_date',
                openAppointmentsTab: sub.id == 'calender_appointments',
                date: DateTime.now(),
              );
            },
          ),
    ];
  }

  /// Reports › General Ledger, Sales Analysis, … (and GST reports for firms
  /// with a GST number) open the Reports page with that report selected.
  List<SearchResult> _reportItems(SideNavBarConstant reports, String query) {
    SearchResult item(String path, String id, String title, IconData icon) =>
        SearchResult(
          parentPath: path,
          title: title,
          icon: icon,
          open: () {
            selectedTabId.value = reports.id;
            SectionFocusRequest.request(tabId: reports.id, targetId: id);
          },
        );

    bool matches(String path, String title, String subtitle) =>
        '$path > $title'.toLowerCase().contains(query) ||
        subtitle.toLowerCase().contains(query);

    final results = <SearchResult>[
      for (final head in kReportHeads)
        if (matches(reports.name, head.title, head.subtitle))
          item(reports.name, head.id, head.title, head.icon),
    ];

    if (firmHasGst()) {
      final gstPath = '${reports.name} > GST';
      for (final section in kGstSections) {
        if (matches(gstPath, section.title, section.subtitle)) {
          results.add(item(gstPath, section.id, section.title, section.icon));
        }
      }
    }
    return results;
  }

  // ── Record rows ───────────────────────────────────────────────────────────

  SearchResult _recordResult(GlobalSearchHit hit) {
    return SearchResult(
      parentPath: hit.sectionLabel,
      title: hit.title,
      subtitle: hit.subtitle,
      icon: hit.icon,
      open: () => _openHit(hit),
    );
  }

  void _openHit(GlobalSearchHit hit) {
    // Select the section first: some sections reset their selection when
    // they become active, and the request below must win over that.
    selectedTabId.value = hit.tabId;
    switch (hit.kind) {
      case GlobalSearchKind.hearing:
        CalendarFocusRequest.request(openHearingsTab: true, date: hit.date);
      case GlobalSearchKind.appointment:
        CalendarFocusRequest.request(openAppointmentsTab: true, date: hit.date);
      default:
        SectionFocusRequest.request(tabId: hit.tabId, targetId: hit.targetId);
    }
  }

  String _getFullParentPath(String parentId) {
    if (parentId.isEmpty) return '';
    try {
      final parent = tabBarValues.firstWhere((e) => e.id == parentId);
      final grandParentPath = _getFullParentPath(parent.parentId);
      if (grandParentPath.isEmpty) return parent.name;
      return '$grandParentPath > ${parent.name}';
    } catch (_) {
      return '';
    }
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        if (_selectedIndex < _filteredItems.length - 1) {
          setState(() {
            _selectedIndex++;
          });
          _scrollToIndex(_selectedIndex);
        }
      } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        if (_selectedIndex > 0) {
          setState(() {
            _selectedIndex--;
          });
          _scrollToIndex(_selectedIndex);
        }
      } else if (event.logicalKey == LogicalKeyboardKey.enter) {
        _selectItem(_selectedIndex);
      } else if (event.logicalKey == LogicalKeyboardKey.escape) {
        Navigator.of(context).pop();
      }
    }
  }

  double _heightOf(SearchResult item) =>
      item.isRecord ? _recordItemHeight : _itemHeight;

  void _scrollToIndex(int index) {
    if (!_scrollController.hasClients) return;

    final double viewportHeight = _scrollController.position.viewportDimension;
    final double scrollOffset = _scrollController.offset;
    double itemTop = 0;
    for (var i = 0; i < index; i++) {
      itemTop += _heightOf(_filteredItems[i]);
    }
    final double itemBottom = itemTop + _heightOf(_filteredItems[index]);

    if (itemTop < scrollOffset) {
      _scrollController.animateTo(
        itemTop,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeInOut,
      );
    } else if (itemBottom > scrollOffset + viewportHeight) {
      _scrollController.animateTo(
        itemBottom - viewportHeight,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeInOut,
      );
    }
  }

  void _selectItem(int index) {
    // Enter can arrive both as a key event and as the field's submit.
    if (_closing) return;
    if (index >= 0 && index < _filteredItems.length) {
      _closing = true;
      final item = _filteredItems[index];
      item.open();
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final brandColor = colorScheme.primary;

    return KeyboardListener(
      focusNode: _keyboardFocusNode,
      onKeyEvent: _handleKeyEvent,
      autofocus: true,
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Container(
          width: 600,
          constraints: const BoxConstraints(maxHeight: 500),
          decoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.5),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.2),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          clipBehavior: Clip.hardEdge,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Search Input Box
              Container(
                height: 56,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: isDark ? colorScheme.surfaceContainerHighest : colorScheme.surfaceContainerHighest,
                  border: Border(
                    bottom: BorderSide(color: brandColor, width: 1.5),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.search_rounded,
                      color: brandColor,
                      size: 22,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        selectAllOnFocus: false,
                        controller: _searchController,
                        focusNode: _searchFocusNode,
                        style: const TextStyle(fontSize: 16),
                        decoration: InputDecoration(
                          hintText: 'Search pages, cases, tasks, invoices...',
                          hintStyle: TextStyle(
                            color: colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                          filled: false,
                          hoverColor: Colors.transparent,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          isDense: true,
                        ),
                        onSubmitted: (_) {
                          _selectItem(_selectedIndex);
                        },
                      ),
                    ),
                    if (_isSearchingRecords || _searchingOlderCases)
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: brandColor,
                        ),
                      ),
                  ],
                ),
              ),

              // Results List
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: colorScheme.surface,
                  ),
                  child: _filteredItems.isEmpty
                      ? Center(
                          child: Text(
                            _isSearchingRecords
                                ? 'Searching...'
                                : _searchingOlderCases
                                ? 'Searching older cases...'
                                : _olderCasesNote ?? 'No results found',
                            style: TextStyle(
                              color: colorScheme.onSurface.withValues(alpha: 0.5),
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: _scrollController,
                          itemCount: _filteredItems.length,
                          padding: EdgeInsets.zero,
                          itemBuilder: (context, index) {
                            final item = _filteredItems[index];
                            final isSelected = index == _selectedIndex;
                            final parentPath = item.parentPath;

                            final titleText = RichText(
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              text: TextSpan(
                                style: TextStyle(
                                  color: colorScheme.onSurface,
                                  fontSize: 14,
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                                children: [
                                  if (parentPath.isNotEmpty) ...[
                                    TextSpan(
                                      text: '$parentPath ',
                                    ),
                                    TextSpan(
                                      text: '> ',
                                      style: TextStyle(
                                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                                      ),
                                    ),
                                    TextSpan(text: item.title),
                                  ] else ...[
                                    TextSpan(text: item.title),
                                  ],
                                ],
                              ),
                            );

                            return SizedBox(
                              height: _heightOf(item),
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  hoverColor: Colors.transparent,
                                  splashColor: Colors.transparent,
                                  highlightColor: Colors.transparent,
                                  onTap: () => _selectItem(index),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? brandColor.withValues(alpha: 0.1)
                                          : Colors.transparent,
                                      border: Border(
                                        bottom: BorderSide(
                                          color: colorScheme.outline.withValues(alpha: 0.2),
                                        ),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          item.icon ?? Icons.circle_outlined,
                                          size: 20,
                                          color: isSelected
                                              ? brandColor
                                              : colorScheme.onSurface.withValues(alpha: 0.7),
                                        ),
                                        const SizedBox(width: 16),
                                        Expanded(
                                          child: item.isRecord
                                              ? Column(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    titleText,
                                                    if (item.subtitle!.isNotEmpty) ...[
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        item.subtitle!,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 12,
                                                          color: colorScheme.onSurface
                                                              .withValues(alpha: 0.6),
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                )
                                              : titleText,
                                        ),
                                        if (isSelected)
                                          Icon(
                                            Icons.keyboard_return_rounded,
                                            size: 16,
                                            color: colorScheme.onSurface.withValues(alpha: 0.5),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ),

              // Partial sync: older cases being looked up / not searchable.
              if (_filteredItems.isNotEmpty &&
                  (_searchingOlderCases || _olderCasesNote != null))
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _searchingOlderCases
                            ? Icons.cloud_sync_outlined
                            : Icons.cloud_off_outlined,
                        size: 14,
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _searchingOlderCases
                              ? 'Searching older cases...'
                              : _olderCasesNote!,
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurface.withValues(alpha: 0.6),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              // Footer
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: isDark ? colorScheme.surfaceContainerHighest : colorScheme.surfaceContainerHighest,
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.5),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    _buildShortcutHint('↑ ↓', 'To Navigate', colorScheme),
                    const SizedBox(width: 16),
                    Container(
                      width: 1,
                      height: 16,
                      color: colorScheme.onSurface.withValues(alpha: 0.2),
                    ),
                    const SizedBox(width: 16),
                    _buildShortcutHint('↵', 'To Select', colorScheme),
                    const Spacer(),
                    _buildShortcutHint('ESC', 'To Close', colorScheme),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildShortcutHint(String key, String label, ColorScheme colorScheme) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: colorScheme.onSurface.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            key,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
      ],
    );
  }
}
