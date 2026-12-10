import 'package:material_ui/material_ui.dart';

import '../Components/navbar/bottom_nav_bar.dart';

/// The back arrow used as an [AppBar.leading].
///
/// Where the nav is the floating pill on the right (see
/// [BottomNavBar.usesSidePill]) the arrow is not drawn here. [PhoneScaffold]
/// notices this widget in its app bar and shows [FloatingBackButton], a circle
/// in the right-hand column, instead.
class AppBackButton extends StatelessWidget {
  /// Defaults to popping the current route.
  final VoidCallback? onPressed;
  final String? tooltip;

  /// When false the button is shown but does nothing.
  final bool enabled;

  /// Size of the arrow in the app bar; the default of [IconButton] if null.
  final double? iconSize;

  const AppBackButton({
    super.key,
    this.onPressed,
    this.tooltip,
    this.enabled = true,
    this.iconSize,
  });

  VoidCallback? resolve(BuildContext context) {
    if (!enabled) return null;
    return onPressed ?? () => Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    if (BottomNavBar.usesSidePill(context)) return const SizedBox.shrink();
    return IconButton(
      icon: Icon(
        Icons.arrow_back_ios_new_rounded,
        color: Theme.of(context).colorScheme.onSurface,
        size: iconSize,
      ),
      tooltip: tooltip,
      onPressed: resolve(context),
    );
  }
}

/// Round back button that sits in the right-hand column, in the same style
/// as the side nav pill.
class FloatingBackButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final String? tooltip;

  static const double size = 44;

  const FloatingBackButton({super.key, this.onPressed, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: tooltip ?? 'Back',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colorScheme.surface,
          shape: BoxShape.circle,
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
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 18,
                color: onPressed == null
                    ? colorScheme.onSurface.withValues(alpha: 0.3)
                    : colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
