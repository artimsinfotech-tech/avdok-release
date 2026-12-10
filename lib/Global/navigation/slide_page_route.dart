import 'package:cupertino_ui/cupertino_ui.dart';

/// A right-to-left slide route that supports the iOS back-swipe gesture.
///
/// The app previously pushed pages with a hand-rolled [PageRouteBuilder] and a
/// [SlideTransition]. That produced the right visual, but a plain
/// [PageRouteBuilder] has no interactive pop, so the iOS edge-swipe-to-go-back
/// gesture never fired.
///
/// [CupertinoPageRoute] mixes in `CupertinoRouteTransitionMixin`, which supplies
/// both the horizontal slide (with parallax on the outgoing page) and the
/// interactive pop gesture. Behaviour is consistent on Android, where the
/// transition stays a horizontal slide.
class SlidePageRoute<T> extends CupertinoPageRoute<T> {
  SlidePageRoute({
    required super.builder,
    super.settings,
    super.maintainState,
    super.fullscreenDialog,
    super.title,
  });
}
