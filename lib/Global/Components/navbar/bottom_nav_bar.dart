import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import '../../functions/user_permission.dart';

class BottomNavBar extends StatefulWidget {
  final int currentIndex;
  final Function(int) onTap;

  /// [Axis.horizontal] is the regular bottom bar. [Axis.vertical] renders a
  /// floating, fully rounded pill (icons only) meant to sit on the right
  /// edge; see [usesSidePill] for when it is used.
  final Axis axis;

  /// Width reserved by the vertical pill, including its outer margin.
  static const double verticalExtent = 72;

  /// Whether the nav should be the floating pill on the right instead of the
  /// bottom bar.
  ///
  /// - Landscape: always the pill.
  /// - Portrait on a folded foldable (the iPhone Duo's outer screen, about
  ///   466x678 pt): the pill too. Flutter on iOS does not report the fold
  ///   state, so it is recognised by its shape — narrow and nearly square,
  ///   unlike any regular phone (height/width of 1.7 and up).
  /// - Portrait on an unfolded foldable, a regular phone or a tablet: the
  ///   bottom bar.
  static bool usesSidePill(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (size.width > size.height) return true;
    return size.width < 560 && size.height / size.width < 1.6;
  }

  const BottomNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.axis = Axis.horizontal,
  });

  @override
  State<BottomNavBar> createState() => _BottomNavBarState();
}

class _BottomNavBarState extends State<BottomNavBar> {
  /// Maps bottom nav index to tab ID
  static const _tabIds = [
    'dashboard',
    'cases',
    'calendar',
    'tasks',
    'settings',
  ];

  Set<String> _visibleTabIds = {};
  StreamSubscription<Set<String>>? _permissionSub;

  @override
  void initState() {
    super.initState();
    _subscribeToPermissions();
  }

  void _subscribeToPermissions() {
    _permissionSub?.cancel();
    // Subscribe once and update state on every emission — this fixes the
    // "tap required to show tabs" bug caused by creating a new stream on every
    // build() and having no initialData in the StreamBuilder.
    _permissionSub = watchVisibleTabIds().listen((ids) {
      if (mounted) {
        setState(() {
          _visibleTabIds = ids;
        });
      }
    });
  }

  @override
  void dispose() {
    _permissionSub?.cancel();
    super.dispose();
  }

  List<_NavItemData> _getAllItems() {
    return [
      _NavItemData(
        tabId: 'dashboard',
        icon: CupertinoIcons.home,
        activeIcon: CupertinoIcons.house_fill,
        label: 'Home',
      ),
      _NavItemData(
        tabId: 'cases',
        icon: CupertinoIcons.briefcase,
        activeIcon: CupertinoIcons.briefcase_fill,
        label: 'Cases',
      ),
      _NavItemData(
        tabId: 'calendar',
        icon: CupertinoIcons.calendar,
        activeIcon: CupertinoIcons.calendar_today,
        label: 'Calendar',
      ),
      _NavItemData(
        tabId: 'tasks',
        icon: CupertinoIcons.checkmark_square,
        activeIcon: CupertinoIcons.checkmark_square_fill,
        label: 'Tasks',
      ),
      _NavItemData(
        tabId: 'settings',
        icon: CupertinoIcons.ellipsis_circle,
        activeIcon: CupertinoIcons.ellipsis_circle_fill,
        label: 'More',
      ),
    ];
  }

  List<int> _getVisibleIndices() {
    return List.generate(_tabIds.length, (i) => i).where((i) {
      // Settings tab (index 4) is always visible
      if (i == 4) return true;
      return _visibleTabIds.contains(_tabIds[i]);
    }).toList();
  }

  int _getAdjustedIndex(int currentIndex, List<int> visibleIndices) {
    final adjusted = visibleIndices.indexOf(currentIndex);
    return adjusted == -1 ? 0 : adjusted;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final allItems = _getAllItems();
    final visibleIndices = _getVisibleIndices();

    // BottomNavigationBar requires at least 2 items
    // If less than 2 items are visible, return empty container
    if (visibleIndices.length < 2) {
      return const SizedBox.shrink();
    }

    final adjustedIndex = _getAdjustedIndex(
      widget.currentIndex,
      visibleIndices,
    );

    if (widget.axis == Axis.vertical) {
      return _buildVerticalPill(
        colorScheme,
        allItems,
        visibleIndices,
        adjustedIndex,
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.035),
            blurRadius: 16,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 4, left: 8, right: 8),
          child: SizedBox(
            height: 52,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: List.generate(visibleIndices.length, (visibleIdx) {
                final originalIndex = visibleIndices[visibleIdx];
                final item = allItems[originalIndex];
                final isSelected = visibleIdx == adjustedIndex;

                return Expanded(
                  child: _NoSplashInkWell(
                    onTap: () => widget.onTap(originalIndex),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          isSelected ? item.activeIcon : item.icon,
                          size: 20,
                          color: isSelected
                              ? colorScheme.tertiary
                              : colorScheme.onSurface.withValues(alpha: 0.4),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item.label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: isSelected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: isSelected
                                ? colorScheme.tertiary
                                : colorScheme.onSurface.withValues(alpha: 0.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVerticalPill(
    ColorScheme colorScheme,
    List<_NavItemData> allItems,
    List<int> visibleIndices,
    int adjustedIndex,
  ) {
    const itemSize = 44.0;

    return SafeArea(
      left: false,
      right: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              // Taller than wide, so this rounds the top and bottom fully.
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: colorScheme.onSurface.withValues(alpha: 0.06),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 16,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: SingleChildScrollView(
              reverse: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                // Stack upwards from the bottom: Home is lowest, then Cases,
                // Calendar and so on above it.
                verticalDirection: VerticalDirection.up,
                children: [
                  ...List.generate(visibleIndices.length, (visibleIdx) {
                    final originalIndex = visibleIndices[visibleIdx];
                    final item = allItems[originalIndex];
                    final isSelected = visibleIdx == adjustedIndex;
                    final color = isSelected
                        ? colorScheme.tertiary
                        : colorScheme.onSurface.withValues(alpha: 0.4);

                    return Semantics(
                      button: true,
                      selected: isSelected,
                      label: item.label,
                      child: _NoSplashInkWell(
                        onTap: () => widget.onTap(originalIndex),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOut,
                          width: itemSize,
                          height: itemSize,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isSelected
                                ? colorScheme.tertiary.withValues(alpha: 0.12)
                                : Colors.transparent,
                          ),
                          child: Icon(
                            isSelected ? item.activeIcon : item.icon,
                            size: 22,
                            color: color,
                          ),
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
    );
  }
}

class _NavItemData {
  final String tabId;
  final IconData icon;
  final IconData activeIcon;
  final String label;

  _NavItemData({
    required this.tabId,
    required this.icon,
    required this.activeIcon,
    required this.label,
  });
}

class _NoSplashInkWell extends InkWell {
  const _NoSplashInkWell({super.onTap, required super.child})
    : super(
        splashFactory: NoSplash.splashFactory,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
      );
}
