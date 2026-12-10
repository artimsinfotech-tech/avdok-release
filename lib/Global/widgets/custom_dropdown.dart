import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import '../Components/confirmation_dialog.dart';

class CustomDropdown<T> extends StatefulWidget {
  final T? value;
  final String? title;
  final List<DropdownMenuItem<T>> items;
  final List<DropdownMenuEntry<T>>? menuEntries;
  final ValueChanged<T?>? onChanged;
  final String hintText;
  final bool validate;
  final bool isRequired;
  final Color? fillColor;
  final double? menuWidth;
  final double menuMaxHeight;

  // Add New Button parameters
  final bool showAddButton;
  final String addButtonText;
  final IconData? addButtonIcon;
  final VoidCallback? onAddPressed;

  // Confirmation dialog parameters for Add button
  final bool requireConfirmation;
  final String? confirmationTitle;
  final String? confirmationMessage;
  final String? confirmationConfirmText;
  final String? confirmationCancelText;
  final IconData? confirmationIcon;
  final bool confirmationIsDestructive;
  final bool readOnly;
  final bool isLoading;

  // Shows a red delete button beside the field while a value is selected, so
  // an optional selection made by mistake can be removed (calls
  // onChanged(null)). Ignored when read-only, loading or [isRequired].
  final bool allowClear;

  // Search functionality
  final bool showSearch;
  final String searchHintText;

  // Callback to get searchable text for non-Text items
  final String Function(DropdownMenuItem<T> item)? searchTextBuilder;

  // Called with the search text as it is typed (and '' when cleared), for
  // pickers that look further than their current items (a server search);
  // new items arrive through [items] and the open menu refreshes.
  final ValueChanged<String>? onSearchChanged;

  // Callback to build custom selected item display
  final Widget Function(T? value)? selectedItemBuilder;

  const CustomDropdown({
    super.key,
    required this.value,
    this.title,
    this.items = const [],
    this.menuEntries,
    required this.onChanged,
    required this.hintText,
    this.validate = true,
    this.isRequired = false,
    this.fillColor,
    this.menuWidth,
    this.menuMaxHeight = 400,
    this.showAddButton = false,
    this.addButtonText = 'Add New',
    this.addButtonIcon,
    this.onAddPressed,
    this.requireConfirmation = true,
    this.confirmationTitle,
    this.confirmationMessage,
    this.confirmationConfirmText = 'Continue',
    this.confirmationCancelText = 'Cancel',
    this.confirmationIcon,
    this.confirmationIsDestructive = false,
    this.readOnly = false,
    this.isLoading = false,
    this.allowClear = false,
    this.showSearch = false,
    this.searchHintText = 'Search...',
    this.searchTextBuilder,
    this.selectedItemBuilder,
    this.onSearchChanged,
  });

  @override
  State<CustomDropdown<T>> createState() => _CustomDropdownState<T>();
}

class _CustomDropdownState<T> extends State<CustomDropdown<T>> {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _overlayEntry;
  final FocusNode _focusNode = FocusNode();
  final GlobalKey _targetKey = GlobalKey();
  final GlobalKey<FormFieldState<T>> _formFieldKey =
      GlobalKey<FormFieldState<T>>();
  bool _isOpen = false;

  // Search state
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  final FocusNode _searchFocusNode = FocusNode();

  bool get _isLoading =>
      widget.isLoading ||
      widget.hintText.trim().toLowerCase().startsWith('loading');

  @override
  void dispose() {
    // Tear down the overlay BEFORE disposing the search controller: the
    // removal path unfocuses + clears the search field, and calling clear()
    // on an already-disposed controller throws in debug builds. The setState
    // inside _removeOverlay is skipped here — this element is already being
    // unmounted, so notify: false avoids touching a defunct element.
    _removeOverlay(notify: false);
    _focusNode.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CustomDropdown<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Sync the FormField's internal value only when the widget's value
    // actually changed. (The previous `|| widget.value != null` condition was
    // true on EVERY parent rebuild whenever any value was selected, so each
    // setState in a form with N dropdowns scheduled N post-frame didChange
    // calls + FormField rebuilds — noticeable CPU churn on big forms.)
    if (widget.value != oldWidget.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _formFieldKey.currentState?.didChange(widget.value);
        }
      });
    }
    // Keep an open menu visible when its options refresh asynchronously,
    // or close it if the dropdown transitioned to a loading state.
    if (_isOpen && _isLoading) {
      _removeOverlay();
    } else if (_isOpen &&
        (widget.items != oldWidget.items ||
            widget.menuEntries != oldWidget.menuEntries)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isOpen) _overlayEntry?.markNeedsBuild();
      });
    }
  }

  void _removeOverlay({bool notify = true}) {
    _overlayEntry?.remove();
    _overlayEntry = null;
    if (_isOpen) {
      _isOpen = false;
      // Drop focus from the search field so that reopening the dropdown can
      // re-request it (a request on an already-focused node is a no-op and
      // the keyboard would never appear).
      _searchFocusNode.unfocus();
      // Clear search when closing
      _searchController.clear();
      _searchQuery = '';
      if (notify && mounted) {
        setState(() {});
      }
    }
  }

  /// Whether this dropdown renders from [CustomDropdown.menuEntries]
  /// instead of [CustomDropdown.items].
  bool get _useEntries => widget.menuEntries != null;

  List<DropdownMenuEntry<T>> get _effectiveEntries =>
      widget.menuEntries ?? const [];

  /// Filter menu entries based on search query (searches entry labels).
  List<DropdownMenuEntry<T>> _getFilteredEntries() {
    final entries = _effectiveEntries;
    if (!widget.showSearch || _searchQuery.isEmpty) {
      return entries;
    }

    final query = _searchQuery.toLowerCase().trim();
    if (query.isEmpty) {
      return entries;
    }

    return entries
        .where((entry) => entry.label.toLowerCase().contains(query))
        .toList();
  }

  /// Filter items based on search query
  List<DropdownMenuItem<T>> _getFilteredItems() {
    if (!widget.showSearch || _searchQuery.isEmpty) {
      return widget.items;
    }

    final query = _searchQuery.toLowerCase().trim();
    if (query.isEmpty) {
      return widget.items;
    }

    return widget.items.where((item) {
      // Use searchTextBuilder if provided
      if (widget.searchTextBuilder != null) {
        final text = widget.searchTextBuilder!(item).toLowerCase();
        return text.contains(query);
      }
      // Extract text from the item's child widget
      if (item.child is Text) {
        final textWidget = item.child as Text;
        final text = (textWidget.data ?? '').toLowerCase();
        // Search in the full text (includes applicant name, respondent name, and case number)
        return text.contains(query);
      }
      // For other widget types, include them by default
      return true;
    }).toList();
  }

  Future<bool?> _showConfirmationDialog(BuildContext context) async {
    return await ConfirmationDialog.show(
      context: context,
      title:
          widget.confirmationTitle ??
          'Create New ${widget.addButtonText.replaceAll('Add New ', '')}',
      message:
          widget.confirmationMessage ??
          'You are about to create a new ${widget.addButtonText.replaceAll('Add New ', '').toLowerCase()}. After creating it, you can select it from the dropdown.',
      confirmText: widget.confirmationConfirmText ?? 'Continue',
      cancelText: widget.confirmationCancelText ?? 'Cancel',
      icon:
          widget.confirmationIcon ??
          widget.addButtonIcon ??
          Icons.add_circle_outline_rounded,
      isDestructive: widget.confirmationIsDestructive,
      onConfirm: () {},
    );
  }

  void _toggleDropdown(BuildContext context) {
    if (_isLoading) return;
    if (_isOpen) {
      _removeOverlay();
      setState(() {});
    } else {
      _showDropdown(context);
    }
  }

  void _showDropdown(BuildContext context) {
    if (_isLoading) return;
    _removeOverlay();

    final RenderBox? renderBox =
        _targetKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;
    final size = renderBox.size;
    final colorScheme = Theme.of(context).colorScheme;

    // Calculate position to determine if menu should open above or below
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

    // Determine if menu should open above or below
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
                          child: SizedBox(
                            height: 34,
                            child: TextField(
                              selectAllOnFocus: false,
                              controller: _searchController,
                              focusNode: _searchFocusNode,
                              autofocus: true,
                              maxLines: 1,
                              minLines: 1,
                              style: const TextStyle(fontSize: 12),
                              textAlignVertical: TextAlignVertical.center,
                              onChanged: (value) {
                                _searchQuery = value;
                                // Force the overlay to rebuild so the filtered list updates
                                _overlayEntry?.markNeedsBuild();
                                widget.onSearchChanged?.call(value);
                              },
                              decoration: InputDecoration(
                                hintText: widget.searchHintText,
                                hintStyle: const TextStyle(fontSize: 12),
                                prefixIcon: const Icon(Icons.search, size: 18),
                                prefixIconConstraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.clear, size: 18),
                                        constraints: const BoxConstraints(
                                          minWidth: 32,
                                          minHeight: 32,
                                        ),
                                        padding: EdgeInsets.zero,
                                        onPressed: () {
                                          _searchController.clear();
                                          _searchQuery = '';
                                          // Force the overlay to rebuild so the filtered list updates
                                          _overlayEntry?.markNeedsBuild();
                                          widget.onSearchChanged?.call('');
                                        },
                                      )
                                    : null,
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: BorderSide(
                                    color: colorScheme.outline.withValues(
                                      alpha: 0.6,
                                    ),
                                    width: 0.5,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: BorderSide(
                                    color: colorScheme.outline.withValues(
                                      alpha: 0.6,
                                    ),
                                    width: 0.5,
                                  ),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(6),
                                  borderSide: BorderSide(
                                    color: colorScheme.primary,
                                    width: 0.5,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      // Fixed "Add New" button at the top
                      if (widget.showAddButton && widget.onAddPressed != null)
                        Container(
                          width: size.width,
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ),
                          ),
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: InkWell(
                              onTap: () async {
                                _removeOverlay();

                                // Show confirmation dialog if required
                                if (widget.requireConfirmation) {
                                  final confirmed =
                                      await _showConfirmationDialog(context);
                                  if (confirmed == true) {
                                    widget.onAddPressed?.call();
                                  }
                                } else {
                                  widget.onAddPressed?.call();
                                }
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    if (widget.addButtonIcon != null)
                                      Icon(
                                        widget.addButtonIcon,
                                        size: 18,
                                        color: colorScheme.primary,
                                      ),
                                    if (widget.addButtonIcon != null)
                                      const SizedBox(width: 8),
                                    Text(
                                      widget.addButtonText,
                                      style: TextStyle(
                                        color: colorScheme.primary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      // Scrollable list of results (search field & Add
                      // button stay pinned above it)
                      Flexible(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Menu items
                              if (widget.showSearch &&
                                  _searchQuery.isNotEmpty &&
                                  (_useEntries
                                      ? _getFilteredEntries().isEmpty
                                      : _getFilteredItems().isEmpty))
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
                                          color: colorScheme.onSurface
                                              .withValues(alpha: 0.6),
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else if (_useEntries)
                                ..._getFilteredEntries().map((entry) {
                                  final currentValue =
                                      _formFieldKey.currentState?.value ??
                                      widget.value;
                                  final isSelected =
                                      entry.value == currentValue;
                                  return InkWell(
                                    onTap: () {
                                      widget.onChanged?.call(entry.value);
                                      _formFieldKey.currentState?.didChange(
                                        entry.value,
                                      );
                                      _removeOverlay();
                                      setState(() {});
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
                                      child: DefaultTextStyle(
                                        style:
                                            Theme.of(context)
                                                .textTheme
                                                .bodyMedium
                                                ?.copyWith(height: 1.3) ??
                                            const TextStyle(height: 1.3),
                                        child:
                                            entry.labelWidget ??
                                            Text(
                                              entry.label,
                                              maxLines: null,
                                              softWrap: true,
                                            ),
                                      ),
                                    ),
                                  );
                                })
                              else
                                ..._getFilteredItems().map((item) {
                                  final currentValue =
                                      _formFieldKey.currentState?.value ??
                                      widget.value;
                                  final isSelected = item.value == currentValue;
                                  return InkWell(
                                    onTap: () {
                                      widget.onChanged?.call(item.value);
                                      _formFieldKey.currentState?.didChange(
                                        item.value,
                                      );
                                      _removeOverlay();
                                      setState(() {});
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
                                  );
                                }),
                            ],
                          ),
                        ),
                      ),
                    ],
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

    // Request focus on search field after the overlay is rendered
    if (widget.showSearch) {
      void focusSearch() {
        if (mounted && _isOpen && !_searchFocusNode.hasFocus) {
          _searchFocusNode.requestFocus();
        }
      }

      WidgetsBinding.instance.addPostFrameCallback((_) => focusSearch());
      // Retries in case the overlay entry was built after the first request
      // (race with overlay insertion) or another widget stole focus on open.
      Future<void>.delayed(const Duration(milliseconds: 100), focusSearch);
      Future<void>.delayed(const Duration(milliseconds: 300), focusSearch);
    }
  }

  Widget _buildHintText() {
    final colorScheme = Theme.of(context).colorScheme;
    return Text(
      widget.hintText,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: colorScheme.onSurface.withValues(alpha: 0.5),
        fontSize: 14,
        fontWeight: FontWeight.w400,
      ),
    );
  }

  Widget _buildSelectedItemWidget(T? currentValue) {
    // Menu-entries mode: match against entry labels instead of items.
    if (_useEntries) {
      final matches = _effectiveEntries
          .where((entry) => entry.value == currentValue)
          .toList();
      if (currentValue == null ||
          (currentValue is String && (currentValue as String).isEmpty) ||
          matches.isEmpty) {
        return _buildHintText();
      }
      final entry = matches.first;
      if (entry.labelWidget != null) {
        return SizedBox(
          width: double.infinity,
          child: DefaultTextStyle(
            style: Theme.of(context).textTheme.bodyMedium ?? const TextStyle(),
            child: entry.labelWidget!,
          ),
        );
      }
      return Text(entry.label, maxLines: 1, overflow: TextOverflow.ellipsis);
    }

    final hasMatch = widget.items.any((item) => item.value == currentValue);

    if (currentValue == null ||
        (currentValue is String && (currentValue as String).isEmpty) ||
        !hasMatch) {
      return _buildHintText();
    }

    // Use custom selectedItemBuilder if provided
    if (widget.selectedItemBuilder != null) {
      return widget.selectedItemBuilder!(currentValue);
    }

    final selectedItem = widget.items.firstWhere(
      (item) => item.value == currentValue,
    );

    if (selectedItem.child is Text) {
      final textWidget = selectedItem.child as Text;
      return Text(
        textWidget.data ?? '',
        style: textWidget.style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    return selectedItem.child;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    // Wrap the DropdownButtonFormField in a fixed-height SizedBox + Stack so that the error text
    // (which is invisible) can overflow downwards without shrinking the input field's border box.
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
        FormField<T>(
          key: _formFieldKey,
          initialValue: widget.value,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          validator: widget.validate
              ? (val) {
                  // Use widget.value as the source of truth so that a freshly
                  // selected value (which the parent already holds) is never
                  // treated as missing, even if the FormField's internal state
                  // hasn't been synced yet.
                  final effectiveValue =
                      (val != null &&
                          !(val is String && (val as String).isEmpty))
                      ? val
                      : widget.value;
                  if (widget.isRequired &&
                      (effectiveValue == null ||
                          (effectiveValue is String &&
                              (effectiveValue as String).isEmpty))) {
                    return '';
                  }
                  return null;
                }
              : null,
          builder: (FormFieldState<T> state) {
            final field = CompositedTransformTarget(
              link: _layerLink,
              child: SizedBox(
                key: _targetKey,
                width: double.infinity,
                height: AppBreakpoints.isCompact(context) ? 40 : 35,
                child: InkWell(
                  onTap: (widget.readOnly || _isLoading)
                      ? null
                      : () => _toggleDropdown(context),
                  hoverColor: Colors.transparent,
                  splashColor: Colors.transparent,
                  highlightColor: Colors.transparent,
                  child: MouseRegion(
                    cursor: (widget.readOnly || _isLoading)
                        ? SystemMouseCursors.basic
                        : SystemMouseCursors.click,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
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
                        children: [
                          Expanded(
                            child: _buildSelectedItemWidget(state.value),
                          ),
                          if (_isLoading)
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  colorScheme.onSurface.withValues(alpha: 0.6),
                                ),
                              ),
                            )
                          else
                            Icon(
                              _isOpen
                                  ? CupertinoIcons.chevron_up
                                  : CupertinoIcons.chevron_down,
                              size: 16,
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            final showClear =
                widget.allowClear &&
                !widget.isRequired &&
                !widget.readOnly &&
                !_isLoading &&
                state.value != null &&
                !(state.value is String && (state.value as String).isEmpty);
            if (!showClear) return field;
            return Row(
              children: [
                Expanded(child: field),
                const SizedBox(width: 6),
                SizedBox(
                  width: 35,
                  height: 35,
                  child: IconButton(
                    tooltip: 'Remove selection',
                    padding: EdgeInsets.zero,
                    iconSize: 20,
                    color: Colors.red,
                    icon: const Icon(CupertinoIcons.delete),
                    onPressed: () {
                      _removeOverlay();
                      widget.onChanged?.call(null);
                      state.didChange(null);
                      setState(() {});
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
