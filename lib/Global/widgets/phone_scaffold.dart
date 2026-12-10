import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../Components/navbar/bottom_nav_bar.dart';
import 'app_back_button.dart';

/// A [Scaffold] whose body also keeps clear of the left and right safe-area
/// insets.
///
/// A plain [Scaffold] only pads its [AppBar]; the body is left edge to edge.
/// In landscape on devices such as the iPhone Duo the side insets hold the
/// system status column (and, on the home tabs, the floating nav pill), so a
/// body without its own [SafeArea] ends up underneath them.
///
/// Top and bottom are left alone: the app bar, keyboard and the bottom nav bar
/// already handle those. A body that has its own [SafeArea] is unaffected, as
/// the inset is consumed once and not applied twice.
class PhoneScaffold extends StatelessWidget {
  const PhoneScaffold({
    super.key,
    this.appBar,
    this.body,
    this.floatingActionButton,
    this.floatingActionButtonLocation,
    this.floatingActionButtonAnimator,
    this.persistentFooterButtons,
    this.drawer,
    this.endDrawer,
    this.bottomNavigationBar,
    this.bottomSheet,
    this.backgroundColor,
    this.resizeToAvoidBottomInset,
    this.primary = true,
    this.extendBody = false,
    this.extendBodyBehindAppBar = false,
    this.drawerScrimColor,
  });

  final PreferredSizeWidget? appBar;
  final Widget? body;
  final Widget? floatingActionButton;
  final FloatingActionButtonLocation? floatingActionButtonLocation;
  final FloatingActionButtonAnimator? floatingActionButtonAnimator;
  final List<Widget>? persistentFooterButtons;
  final Widget? drawer;
  final Widget? endDrawer;
  final Widget? bottomNavigationBar;
  final Widget? bottomSheet;
  final Color? backgroundColor;
  final bool? resizeToAvoidBottomInset;
  final bool primary;
  final bool extendBody;
  final bool extendBodyBehindAppBar;
  final Color? drawerScrimColor;

  /// The app bar's back button, when it is to be drawn as the circle in the
  /// right-hand column instead (the nav being the pill on the right).
  AppBackButton? _backInColumn(BuildContext context) {
    final appBar = this.appBar;
    final leading = appBar is AppBar ? appBar.leading : null;
    if (leading is! AppBackButton) return null;
    return BottomNavBar.usesSidePill(context) ? leading : null;
  }

  Widget? _buildBody(BuildContext context) {
    final body = this.body;
    if (body == null) return null;

    final back = _backInColumn(context);
    if (back == null) {
      return SafeArea(top: false, bottom: false, child: body);
    }
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 100;

    // The nav is the pill on the right, so the app bar's back arrow is
    // replaced by a circle at the foot of that column. Keep the body clear of
    // the column's full width, as the home tabs do for the pill.
    final rightInset = MediaQuery.paddingOf(context).right;
    final slot = math.max(rightInset, BottomNavBar.verticalExtent);
    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.only(right: slot - rightInset),
          child: SafeArea(top: false, bottom: false, child: body),
        ),
        if (!keyboardOpen)
          Positioned(
            right: 0,
            bottom: 0,
            width: slot,
            child: SafeArea(
              top: false,
              left: false,
              right: false,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Center(
                  child: FloatingBackButton(
                    onPressed: back.resolve(context),
                    tooltip: back.tooltip,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBar,
      body: _buildBody(context),
      // Keep a floating action button left of the back circle's column.
      floatingActionButton:
          floatingActionButton != null && _backInColumn(context) != null
          ? Padding(
              padding: EdgeInsets.only(
                right:
                    math.max(
                      MediaQuery.paddingOf(context).right,
                      BottomNavBar.verticalExtent,
                    ) -
                    MediaQuery.paddingOf(context).right,
              ),
              child: floatingActionButton,
            )
          : floatingActionButton,
      floatingActionButtonLocation: floatingActionButtonLocation,
      floatingActionButtonAnimator: floatingActionButtonAnimator,
      persistentFooterButtons: persistentFooterButtons,
      drawer: drawer,
      endDrawer: endDrawer,
      bottomNavigationBar: bottomNavigationBar,
      bottomSheet: bottomSheet,
      backgroundColor: backgroundColor,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      primary: primary,
      extendBody: extendBody,
      extendBodyBehindAppBar: extendBodyBehindAppBar,
      drawerScrimColor: drawerScrimColor,
    );
  }
}
