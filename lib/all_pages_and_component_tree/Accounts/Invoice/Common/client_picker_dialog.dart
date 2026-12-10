import 'dart:async';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import 'cash_ledger.dart';

class ClientPickerDialog extends StatefulWidget {
  final String? selectedClientId;

  /// Pins a "Cash Ledger" row on top (for bills that need no client). Picking
  /// it returns [CashLedger.pickerId] instead of a client id.
  final bool allowCashLedger;

  /// Whether the Cash Ledger is the current choice (highlights its row).
  final bool cashLedgerSelected;

  const ClientPickerDialog({
    super.key,
    this.selectedClientId,
    this.allowCashLedger = false,
    this.cashLedgerSelected = false,
  });

  static Future<String?> show({
    required BuildContext context,
    String? selectedClientId,
    bool allowCashLedger = false,
    bool cashLedgerSelected = false,
  }) {
    return showDialog<String>(
      context: context,
      builder: (ctx) => ClientPickerDialog(
        selectedClientId: selectedClientId,
        allowCashLedger: allowCashLedger,
        cashLedgerSelected: cashLedgerSelected,
      ),
    );
  }

  @override
  State<ClientPickerDialog> createState() => _ClientPickerDialogState();
}

class _ClientPickerDialogState extends State<ClientPickerDialog> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode(onKeyEvent: _handleSearchKey);
  final ScrollController _scrollController = ScrollController();

  String _searchQuery = '';
  List<Client> _clients = [];
  List<Client> _filteredClients = [];
  int _selectedIndex = 0;
  StreamSubscription<List<Client>>? _clientsSub;

  /// The Cash Ledger row is selected (keyboard: arrow up from the first
  /// client). Only meaningful while [_showCashRow] is true.
  bool _cashRowSelected = false;

  /// The Cash Ledger row is the first row of the list (it scrolls away with
  /// the clients) unless a search text excludes it.
  bool get _showCashRow =>
      widget.allowCashLedger &&
      (_searchQuery.isEmpty ||
          CashLedger.name.toLowerCase().contains(_searchQuery));

  /// Measures the Cash Ledger row for scroll-to-index.
  final GlobalKey _cashKey = GlobalKey();

  /// Keys used to measure each item's actual height for scroll-to-index.
  final List<GlobalKey> _itemKeys = [];

  @override
  void initState() {
    super.initState();
    _setupClientsStream();
    _searchController.addListener(_onSearchChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchFocusNode.requestFocus();
      _preSelectClient();
    });
  }

  void _setupClientsStream() {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.clients)
      ..where((t) => t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    _clientsSub = query.watch().listen((clients) {
      if (mounted) {
        setState(() {
          _clients = clients;
          _applyFilter();
          _preSelectClient();
        });
      }
    });
  }

  void _preSelectClient() {
    if (widget.selectedClientId != null && _filteredClients.isNotEmpty) {
      final idx = _filteredClients.indexWhere(
          (c) => c.id == widget.selectedClientId);
      if (idx >= 0 && idx != _selectedIndex) {
        setState(() => _selectedIndex = idx);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollToIndex(idx);
        });
      }
    }
  }

  @override
  void dispose() {
    _clientsSub?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // -- Keyboard handling (static so it can be the onKeyEvent of the FocusNode) --

  static KeyEventResult _handleSearchKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final state =
        node.context?.findAncestorStateOfType<_ClientPickerDialogState>();
    if (state == null) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      if (state._cashRowSelected) {
        state.setState(() => state._cashRowSelected = false);
        state._scrollToIndex(state._selectedIndex);
      } else if (state._selectedIndex < state._filteredClients.length - 1) {
        state.setState(() => state._selectedIndex++);
        state._scrollToIndex(state._selectedIndex);
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      if (state._showCashRow &&
          !state._cashRowSelected &&
          state._selectedIndex == 0) {
        state.setState(() => state._cashRowSelected = true);
        if (state._scrollController.hasClients) {
          state._scrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 100),
            curve: Curves.easeInOut,
          );
        }
      } else if (state._selectedIndex > 0) {
        state.setState(() => state._selectedIndex--);
        state._scrollToIndex(state._selectedIndex);
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      if (state._cashRowSelected) {
        state._selectCashLedger();
        return KeyEventResult.handled;
      }
      state._selectItem(state._selectedIndex);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(state.context).pop();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  // -- Search -----------------------------------------------------------------

  void _onSearchChanged() {
    setState(() {
      _searchQuery = _searchController.text.toLowerCase();
      _applyFilter();
    });
  }

  void _applyFilter() {
    if (_searchQuery.isEmpty) {
      _filteredClients = _clients;
    } else {
      _filteredClients = _clients.where((c) {
        final name = (c.name ?? '').toLowerCase();
        final email = (c.email ?? '').toLowerCase();
        final refFirm = (c.refFirmName ?? '').toLowerCase();
        final addr = (c.address ?? '').toLowerCase();
        return name.contains(_searchQuery) ||
            email.contains(_searchQuery) ||
            refFirm.contains(_searchQuery) ||
            addr.contains(_searchQuery);
      }).toList();
    }
    _selectedIndex = 0;
    // With no client to pick (empty list or search), Enter chooses the Cash
    // Ledger row if it is showing.
    _cashRowSelected = _showCashRow &&
        (_filteredClients.isEmpty ||
            (widget.cashLedgerSelected && widget.selectedClientId == null));
    _itemKeys
      ..clear()
      ..addAll(List.generate(_filteredClients.length, (_) => GlobalKey()));
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  // -- Scroll helpers ---------------------------------------------------------

  void _scrollToIndex(int index) {
    if (!_scrollController.hasClients) return;

    double itemTop = 0;
    if (_showCashRow) {
      final c = _cashKey.currentContext?.findRenderObject();
      itemTop += c is RenderBox ? c.size.height : 60;
    }
    for (int i = 0; i < index; i++) {
      final h = _itemKeys[i].currentContext?.findRenderObject();
      if (h is RenderBox) {
        itemTop += h.size.height;
      } else {
        itemTop += 60;
      }
    }

    final currentBox = _itemKeys[index].currentContext?.findRenderObject();
    final itemHeight =
        currentBox is RenderBox ? currentBox.size.height : 60.0;
    final itemBottom = itemTop + itemHeight;

    final viewportHeight = _scrollController.position.viewportDimension;
    final scrollOffset = _scrollController.offset;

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

  void _selectCashLedger() {
    Navigator.pop(context, CashLedger.pickerId);
  }

  void _selectItem(int index) {
    if (index >= 0 && index < _filteredClients.length) {
      Navigator.pop(context, _filteredClients[index].id);
    }
  }

  Widget _buildCashRow(ThemeData theme, ColorScheme colorScheme) {
    final brandColor = colorScheme.primary;
    final isSelected = _cashRowSelected ||
        (widget.cashLedgerSelected && widget.selectedClientId == null);
    return Material(
      key: _cashKey,
      color: Colors.transparent,
      child: InkWell(
        hoverColor: Colors.transparent,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        onTap: _selectCashLedger,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: isSelected
                ? brandColor.withValues(alpha: 0.1)
                : brandColor.withValues(alpha: 0.04),
            border: Border(
              bottom: BorderSide(
                color: colorScheme.outline.withValues(alpha: 0.4),
              ),
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.payments_rounded, size: 20, color: brandColor),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      CashLedger.name,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Walk-in / cash sale, no client needed',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.5),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              if (_cashRowSelected)
                Icon(
                  Icons.keyboard_return_rounded,
                  size: 16,
                  color: colorScheme.onSurface.withValues(alpha: 0.5),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // -- Build ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final brandColor = colorScheme.primary;

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Container(
        width: 520,
        constraints: const BoxConstraints(maxHeight: 500),
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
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
            // Search Input
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: isDark
                    ? colorScheme.surfaceContainerHighest
                    : colorScheme.surfaceContainerHighest,
                border: Border(
                  bottom: BorderSide(color: brandColor, width: 1.5),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, color: brandColor, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      selectAllOnFocus: false,
                      controller: _searchController,
                      focusNode: _searchFocusNode,
                      style: const TextStyle(fontSize: 16),
                      decoration: InputDecoration(
                        hintText: 'Search clients...',
                        hintStyle: TextStyle(
                          color:
                              colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                        filled: false,
                        hoverColor: Colors.transparent,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        isDense: true,
                      ),
                      onSubmitted: (_) => _cashRowSelected
                          ? _selectCashLedger()
                          : _selectItem(_selectedIndex),
                    ),
                  ),
                ],
              ),
            ),

            // Results List
            Expanded(
              child: Container(
                color: colorScheme.surface,
                child: _filteredClients.isEmpty && !_showCashRow
                    ? Center(
                        child: Text(
                          _clients.isEmpty
                              ? 'No clients available'
                              : 'No clients found',
                          style: TextStyle(
                            color:
                                colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        // The Cash Ledger row (bill without a client) is the
                        // first row; it scrolls with the clients.
                        itemCount: _filteredClients.length +
                            (_showCashRow ? 1 : 0) +
                            (_showCashRow && _filteredClients.isEmpty ? 1 : 0),
                        padding: EdgeInsets.zero,
                        itemBuilder: (ctx, listIndex) {
                          if (_showCashRow && listIndex == 0) {
                            return _buildCashRow(theme, colorScheme);
                          }
                          final index = _showCashRow ? listIndex - 1 : listIndex;
                          if (index >= _filteredClients.length) {
                            return Padding(
                              padding: const EdgeInsets.all(24),
                              child: Center(
                                child: Text(
                                  _clients.isEmpty
                                      ? 'No clients available'
                                      : 'No clients found',
                                  style: TextStyle(
                                    color: colorScheme.onSurface
                                        .withValues(alpha: 0.5),
                                  ),
                                ),
                              ),
                            );
                          }
                          final client = _filteredClients[index];
                          final isReferred =
                              client.clientSource == 'Referred';
                          final isOrg = client.org == true;
                          final primaryName = isReferred
                              ? (client.refFirmName ??
                                  client.name ??
                                  'Unknown')
                              : (client.name ?? 'Unknown');
                          final secondaryName =
                              isReferred ? client.name : null;
                          final isSelected =
                              !_cashRowSelected && index == _selectedIndex;

                          final address = client.address;
                          final balance =
                              double.tryParse(client.balance ?? '') ?? 0;
                          final hasBalance = client.balance != null &&
                              client.balance!.isNotEmpty;

                          return Material(
                            key: _itemKeys.length > index
                                ? _itemKeys[index]
                                : null,
                            color: Colors.transparent,
                            child: InkWell(
                              hoverColor: Colors.transparent,
                              splashColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                              onTap: () => _selectItem(index),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 10),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? brandColor.withValues(alpha: 0.1)
                                      : Colors.transparent,
                                  border: Border(
                                    bottom: BorderSide(
                                      color: colorScheme.outline
                                          .withValues(alpha: 0.2),
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      isReferred
                                          ? Icons.handshake_outlined
                                          : isOrg
                                              ? Icons.business_rounded
                                              : Icons.person_rounded,
                                      size: 20,
                                      color: isSelected
                                          ? brandColor
                                          : colorScheme.onSurface
                                              .withValues(alpha: 0.7),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            primaryName,
                                            style: theme
                                                .textTheme.bodyMedium
                                                ?.copyWith(
                                              fontWeight: isSelected
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          if (secondaryName != null) ...[
                                            const SizedBox(height: 1),
                                            Text(
                                              secondaryName,
                                              style: theme
                                                  .textTheme.bodySmall
                                                  ?.copyWith(
                                                fontStyle: FontStyle.italic,
                                                color: colorScheme.onSurface
                                                    .withValues(alpha: 0.5),
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                          if (address != null &&
                                              address.isNotEmpty) ...[
                                            const SizedBox(height: 1),
                                            Text(
                                              address,
                                              style: theme
                                                  .textTheme.bodySmall
                                                  ?.copyWith(
                                                color: colorScheme.onSurface
                                                    .withValues(alpha: 0.4),
                                                fontSize: 11,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                              maxLines: 1,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    if (hasBalance) ...[
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: balance < 0
                                              ? colorScheme.error
                                                  .withValues(alpha: 0.08)
                                              : Colors.green
                                                  .withValues(alpha: 0.08),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          border: Border.all(
                                            color: balance < 0
                                                ? colorScheme.error
                                                    .withValues(alpha: 0.3)
                                                : Colors.green
                                                    .withValues(alpha: 0.3),
                                          ),
                                        ),
                                        child: Text(
                                          '\u20B9${NumberFormat('#,##0').format(balance.abs())}',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: balance < 0
                                                ? colorScheme.error
                                                : Colors.green,
                                          ),
                                        ),
                                      ),
                                    ],
                                    if (isSelected) ...[
                                      const SizedBox(width: 8),
                                      Icon(
                                        Icons.keyboard_return_rounded,
                                        size: 16,
                                        color: colorScheme.onSurface
                                            .withValues(alpha: 0.5),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),

            // Footer
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: isDark
                    ? colorScheme.surfaceContainerHighest
                    : colorScheme.surfaceContainerHighest,
                border: Border(
                  top: BorderSide(
                    color: colorScheme.outline.withValues(alpha: 0.5),
                  ),
                ),
              ),
              child: Row(
                children: [
                  _buildShortcutHint(
                      '\u2191 \u2193', 'To Navigate', colorScheme),
                  const SizedBox(width: 16),
                  Container(
                    width: 1,
                    height: 16,
                    color: colorScheme.onSurface.withValues(alpha: 0.2),
                  ),
                  const SizedBox(width: 16),
                  _buildShortcutHint(
                      '\u21B5', 'To Select', colorScheme),
                  const Spacer(),
                  _buildShortcutHint('ESC', 'To Close', colorScheme),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildShortcutHint(
      String key, String label, ColorScheme colorScheme) {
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
