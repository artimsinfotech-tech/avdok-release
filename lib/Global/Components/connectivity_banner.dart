import 'package:material_ui/material_ui.dart';
import 'package:avdok/services/globals.dart';

/// A global banner that appears at the top of the screen when internet is lost.
class ConnectivityBanner extends StatelessWidget {
  final Widget child;

  const ConnectivityBanner({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: Globals.internet,
      builder: (context, isOnline, _) {
        final topPadding = MediaQuery.of(context).padding.top;
        return Material(
          child: isOnline
              ? child
              : Column(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      height: topPadding + 50,
                      padding: EdgeInsets.only(top: topPadding),
                      curve: Curves.easeInOut,
                      color: Colors.redAccent,
                      child: const Center(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.wifi_off_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                            SizedBox(width: 8),
                            Text(
                              "No Internet Connection",
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: MediaQuery.removePadding(
                        context: context,
                        removeTop: true,
                        child: child,
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}
