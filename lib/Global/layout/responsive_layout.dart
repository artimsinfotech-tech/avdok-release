import 'package:material_ui/material_ui.dart';

abstract final class AppBreakpoints {
  static const double compact = 600;
  static const double expanded = 1200;

  static bool isCompact(BuildContext context) =>
      MediaQuery.sizeOf(context).width < compact;

  static bool isExpanded(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= expanded;
}

class ResponsiveLayout extends StatelessWidget {
  const ResponsiveLayout({
    super.key,
    required this.compact,
    required this.expanded,
    this.medium,
    this.expandedBreakpoint,
  });

  final WidgetBuilder compact;
  final WidgetBuilder? medium;
  final WidgetBuilder expanded;
  final double? expandedBreakpoint;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final threshold =
            expandedBreakpoint ??
            (medium != null ? AppBreakpoints.expanded : AppBreakpoints.compact);
        if (constraints.maxWidth >= threshold) {
          return expanded(context);
        }
        if (medium != null && constraints.maxWidth >= AppBreakpoints.compact) {
          return medium!(context);
        }
        return compact(context);
      },
    );
  }
}
