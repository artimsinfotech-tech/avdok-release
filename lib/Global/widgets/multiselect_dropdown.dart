import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

class MultiSelectDropdown<T> extends StatefulWidget {
  final List<T> selectedValues;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<List<T>> onChanged;
  final String? title;
  final String hintText;
  final bool isRequired;
  final bool validate;
  final Color? fillColor;
  final double menuMaxHeight;
  final String searchHintText;
  final bool showSearch;
  final Widget Function(T value)? chipBuilder;
  final String Function(T value)? displayStringForOption;

  /// Optional leading widget (e.g. a photo) for the default selected chip.
  final Widget Function(T value)? chipAvatarBuilder;

  const MultiSelectDropdown({
    super.key,
    required this.selectedValues,
    required this.items,
    required this.onChanged,
    this.title,
    this.hintText = 'Select options',
    this.isRequired = false,
    this.validate = true,
    this.fillColor,
    this.menuMaxHeight = 400,
    this.searchHintText = 'Search...',
    this.showSearch = false,
    this.chipBuilder,
    this.displayStringForOption,
    this.chipAvatarBuilder,
  });

  @override
  State<MultiSelectDropdown<T>> createState() => _MultiSelectDropdownState<T>();
}

class _MultiSelectDropdownState<T> extends MultiSelectDropdownState<T> {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _overlayEntry;
  final FocusNode _focusNode = FocusNode();
  final GlobalKey _targetKey = GlobalKey();
  bool _isOpen = false;

  // Local copy so overlay sees changes immediately without waiting for parent rebuild
  late List<T> _localSelected;

  // Search state
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  final FocusNode _searchFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _localSelected = List.from(widget.selectedValues);
  }

  @override
  void didUpdateWidget(MultiSelectDropdown<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Sync external changes (e.g. chip deletion from outside)
    if (!_isOpen) {
      _localSelected = List.from(widget.selectedValues);
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _removeOverlay();
    super.dispose();
  }

  void _removeOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
    if (_isOpen) {
      _isOpen = false;
      _searchController.clear();
      _searchQuery = '';
      if (mounted) {
        setState(() {});
      }
    }
  }

  /// Filter items based on search query and hide selected items
  List<DropdownMenuItem<T>> _getFilteredItems() {
    List<DropdownMenuItem<T>> items = widget.items.where((item) {
      return !_localSelected.contains(item.value);
    }).toList();

    if (!widget.showSearch || _searchQuery.isEmpty) {
      return items;
    }

    final query = _searchQuery.toLowerCase().trim();
    if (query.isEmpty) {
      return items;
    }

    return items.where((item) {
      if (widget.displayStringForOption != null && item.value != null) {
        final text = widget.displayStringForOption!(item.value as T)
            .toLowerCase();
        return text.contains(query);
      }
      if (item.child is Text) {
        final textWidget = item.child as Text;
        final text = (textWidget.data ?? '').toLowerCase();
        return text.contains(query);
      }
      return true;
    }).toList();
  }

  void _toggleDropdown(BuildContext context) {
    if (_isOpen) {
      _removeOverlay();
      setState(() {});
    } else {
      _showDropdown(context);
    }
  }

  void _showDropdown(BuildContext context) {
    _removeOverlay();

    final RenderBox? renderBox =
        _targetKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final size = renderBox.size;
    final colorScheme = Theme.of(context).colorScheme;

    final RenderBox? overlayBox =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlayBox == null) return;

    final dropdownPosition = renderBox.localToGlobal(
      Offset.zero,
      ancestor: overlayBox,
    );
    final screenHeight = overlayBox.size.height;
    final spaceBelow = screenHeight - (dropdownPosition.dy + size.height);
    final spaceAbove = dropdownPosition.dy;
    final menuHeight = widget.menuMaxHeight;

    final openAbove = spaceBelow < menuHeight && spaceAbove > spaceBelow;

    _overlayEntry = OverlayEntry(
      builder: (context) => GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _removeOverlay,
        child: Stack(
          children: [
            Positioned.fill(child: GestureDetector(onTap: _removeOverlay)),
            CompositedTransformFollower(
              link: _layerLink,
              showWhenUnlinked: false,
              targetAnchor: openAbove
                  ? Alignment.topLeft
                  : Alignment.bottomLeft,
              followerAnchor: openAbove
                  ? Alignment.bottomLeft
                  : Alignment.topLeft,
              offset: const Offset(0, 0),
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: size.width,
                    maxHeight: (openAbove ? spaceAbove : spaceBelow).clamp(
                      0,
                      widget.menuMaxHeight,
                    ),
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Theme.of(
                        context,
                      ).colorScheme.outline.withValues(alpha: 0.8),
                      width: 1,
                    ),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Search TextField
                        if (widget.showSearch)
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  color: colorScheme.outline.withValues(
                                    alpha: 0.8,
                                  ),
                                ),
                              ),
                            ),
                            child: TextField(
                              selectAllOnFocus: false,
                              controller: _searchController,
                              focusNode: _searchFocusNode,
                              autofocus: true,
                              style: const TextStyle(fontSize: 12),
                              onChanged: (value) {
                                _searchQuery = value;
                                _overlayEntry?.markNeedsBuild();
                              },
                              decoration: InputDecoration(
                                hintText: widget.searchHintText,
                                prefixIcon: const Icon(Icons.search, size: 20),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.clear, size: 20),
                                        onPressed: () {
                                          _searchController.clear();
                                          _searchQuery = '';
                                          _overlayEntry?.markNeedsBuild();
                                        },
                                      )
                                    : null,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(
                                    color: colorScheme.tertiary,
                                    width: 1,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(
                                    color: colorScheme.tertiary,
                                    width: 1,
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(
                                    color: colorScheme.tertiary,
                                    width: 1,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        // Menu items
                        if (_getFilteredItems().isEmpty &&
                            widget.showSearch &&
                            _searchQuery.isNotEmpty)
                          Container(
                            width: size.width,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 24,
                            ),
                            child: Column(
                              children: [
                                Icon(
                                  Icons.search_off,
                                  size: 32,
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.4,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'No results found',
                                  style: TextStyle(
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.6,
                                    ),
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          ..._getFilteredItems().map((item) {
                            final isSelected = _localSelected.contains(
                              item.value,
                            );
                            return InkWell(
                              onTap: () {
                                final newSelection = List<T>.from(
                                  _localSelected,
                                );
                                if (isSelected) {
                                  newSelection.remove(item.value);
                                } else if (item.value != null) {
                                  newSelection.add(item.value as T);
                                }
                                _localSelected = newSelection;
                                widget.onChanged(newSelection);
                                _overlayEntry?.markNeedsBuild();
                              },
                              child: Container(
                                width: size.width,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? Theme.of(
                                          context,
                                        ).colorScheme.tertiaryContainer
                                      : null,
                                ),
                                child: Row(
                                  children: [
                                    // Removed checkbox - no tick icons
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: DefaultTextStyle(
                                        style:
                                            Theme.of(context)
                                                .textTheme
                                                .bodyMedium
                                                ?.copyWith(height: 1.3) ??
                                            const TextStyle(height: 1.3),
                                        child: item.child is Text
                                            ? Text(
                                                (item.child as Text).data ?? '',
                                                style:
                                                    (item.child as Text).style,
                                                maxLines: null,
                                                softWrap: true,
                                              )
                                            : item.child,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    Overlay.of(context).insert(_overlayEntry!);
    _isOpen = true;
    setState(() {});

    if (widget.showSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _searchFocusNode.requestFocus();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.title != null) ...[
          RichText(
            text: TextSpan(
              text: widget.title!,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface.withValues(alpha: 0.7),
              ),
              children: [
                if (widget.isRequired)
                  const TextSpan(
                    text: ' *',
                    style: TextStyle(color: Colors.red),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
        ],
        FormField<List<T>>(
          initialValue: widget.selectedValues,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          validator: widget.validate
              ? (val) {
                  if (widget.isRequired && (val == null || val.isEmpty)) {
                    return '';
                  }
                  return null;
                }
              : null,
          builder: (FormFieldState<List<T>> state) {
            return CompositedTransformTarget(
              link: _layerLink,
              child: SizedBox(
                key: _targetKey,
                width: double.infinity,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: InkWell(
                    onTap: () => _toggleDropdown(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color:
                            widget.fillColor ??
                            theme.inputDecorationTheme.fillColor ??
                            colorScheme.surfaceContainerHighest.withValues(
                              alpha: 0.3,
                            ),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: state.hasError
                              ? Colors.red
                              : _isOpen
                              ? colorScheme.tertiary
                              : Colors.transparent,
                          width: 1,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: widget.selectedValues.isEmpty
                                ? Text(
                                    widget.hintText,
                                    style: TextStyle(
                                      color: colorScheme.onSurface.withValues(
                                        alpha: 0.5,
                                      ),
                                      fontSize: 14,
                                      fontWeight: FontWeight.w400,
                                    ),
                                  )
                                : Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: widget.selectedValues.map((
                                      value,
                                    ) {
                                      return widget.chipBuilder?.call(value) ??
                                          _buildDefaultChip(
                                            context,
                                            value,
                                            colorScheme,
                                            theme,
                                          );
                                    }).toList(),
                                  ),
                          ),
                          const SizedBox(width: 8),
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Icon(
                              _isOpen
                                  ? CupertinoIcons.chevron_up
                                  : CupertinoIcons.chevron_down,
                              size: 16,
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildDefaultChip(
    BuildContext context,
    T value,
    ColorScheme colorScheme,
    ThemeData theme,
  ) {
    final displayText =
        widget.displayStringForOption?.call(value) ?? value.toString();

    return Chip(
      avatar: widget.chipAvatarBuilder?.call(value),
      label: Text(
        displayText,
        style: theme.textTheme.bodySmall?.copyWith(
          color: colorScheme.onPrimaryContainer,
        ),
      ),
      deleteIcon: Icon(
        Icons.close,
        size: 16,
        color: colorScheme.onPrimaryContainer,
      ),
      onDeleted: () {
        final newSelection = List<T>.from(widget.selectedValues);
        newSelection.remove(value);
        widget.onChanged(newSelection);
      },
      backgroundColor: colorScheme.primaryContainer,
      padding: EdgeInsets.zero,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    );
  }
}

// Base class to allow state access if needed
abstract class MultiSelectDropdownState<T>
    extends State<MultiSelectDropdown<T>> {}
