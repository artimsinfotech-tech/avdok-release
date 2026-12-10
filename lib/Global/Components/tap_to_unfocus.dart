import 'package:material_ui/material_ui.dart';

/// Dismisses the keyboard / drops text-field focus when the user taps on empty
/// space anywhere in the app.
///
/// This is installed once in `MaterialApp.builder` (see `lib/main.dart`) so it
/// wraps the root [Navigator]. Every route, dialog and modal bottom sheet is
/// therefore covered and individual pages do not need their own
/// `GestureDetector`.
///
/// Interactive children keep working: in Flutter's gesture arena a child that
/// recognises a tap (buttons, list tiles, text fields, dropdown items) wins
/// over an ancestor, so this only fires for taps nothing else claimed.
/// [HitTestBehavior.translucent] is what lets those taps reach the widgets
/// below while still being visible here.
class TapToUnfocus extends StatelessWidget {
  const TapToUnfocus({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      onTap: () {
        final focus = FocusManager.instance.primaryFocus;
        // Only act when something is actually focused, so a stray tap does not
        // churn focus state (and does not fight menus / overlays for it).
        if (focus == null || !focus.hasFocus) return;
        focus.unfocus();
      },
      child: child,
    );
  }
}
