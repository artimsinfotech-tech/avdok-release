import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../all_pages_and_component_tree/Notifications/Common/notification_card.dart';
import '../../services/in_app_notification/in_app_notification_controller.dart';
import '../functions/notification_routing.dart';

/// App-wide layer that shows live notification cards on web, macOS and
/// Windows. Cards burst out of the header notification bell, stack newest
/// first, and leave on their own after the duration chosen in Settings.
///
/// On Android / iOS it returns [child] untouched.
class InAppNotificationHost extends StatefulWidget {
  final Widget child;

  const InAppNotificationHost({super.key, required this.child});

  @override
  State<InAppNotificationHost> createState() => _InAppNotificationHostState();
}

class _InAppNotificationHostState extends State<InAppNotificationHost> {
  static const double _cardWidth = 380;
  static const double _gapBelowBell = 12;
  static const double _edgeMargin = 16;

  final GlobalKey _stackKey = GlobalKey();
  final InAppNotificationController _controller =
      InAppNotificationController.instance;

  @override
  Widget build(BuildContext context) {
    if (!_controller.isSupported) return widget.child;

    return Stack(
      key: _stackKey,
      fit: StackFit.expand,
      children: [
        widget.child,
        ValueListenableBuilder<int>(
          valueListenable: _controller.arrivals,
          builder: (context, _, _) =>
              ValueListenableBuilder<List<InAppNotificationItem>>(
                valueListenable: _controller.items,
                builder: (context, items, _) => _buildLayer(context, items),
              ),
        ),
      ],
    );
  }

  Widget _buildLayer(BuildContext context, List<InAppNotificationItem> items) {
    final size = MediaQuery.sizeOf(context);
    final hostBox = _stackKey.currentContext?.findRenderObject();
    final bellRect = hostBox is RenderBox
        ? _controller.bellRectIn(hostBox)
        : null;

    final cardWidth = math.min(_cardWidth, size.width - _edgeMargin * 2);
    final double right;
    final double top;
    final Offset bellCenter;
    if (bellRect != null) {
      right = (size.width - bellRect.right).clamp(
        _edgeMargin,
        size.width - cardWidth - _edgeMargin,
      );
      top = bellRect.bottom + _gapBelowBell;
      bellCenter = bellRect.center;
    } else {
      right = _edgeMargin + 4;
      top = _edgeMargin + 4;
      bellCenter = Offset(size.width - right - 20, -8);
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        if (bellRect != null)
          Positioned(
            left: bellCenter.dx - 60,
            top: bellCenter.dy - 60,
            width: 120,
            height: 120,
            child: IgnorePointer(
              child: _BellBurst(trigger: _controller.arrivals),
            ),
          ),
        if (bellRect != null)
          Positioned(
            left: bellCenter.dx - _BellNotch.width / 2,
            top: top - _BellNotch.height + 1,
            width: _BellNotch.width,
            height: _BellNotch.height,
            child: IgnorePointer(child: _BellNotch(visible: items.isNotEmpty)),
          ),
        Positioned(
          top: top,
          right: right,
          width: cardWidth,
          // Cards slide down out of this line (just under the bell), so they
          // look like they come out of the icon instead of appearing in place.
          child: ClipRect(
            clipper: const _SlideOutClipper(),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: size.height - top - 8),
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                // Cards unfold from the bell, above this box — don't clip them.
                clipBehavior: Clip.none,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < items.length; i++)
                      _InAppNotificationTile(
                        key: ValueKey(items[i].id),
                        item: items[i],
                      ),
                    _StackFooter(count: items.length),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Clips everything above the card area (so sliding cards are hidden until
/// they pass the bell line) while leaving room for shadows on the other sides.
class _SlideOutClipper extends CustomClipper<Rect> {
  const _SlideOutClipper();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-48, -4, size.width + 48, size.height + 64);

  @override
  bool shouldReclip(_SlideOutClipper oldClipper) => false;
}

// ─────────────────────────────────────────────────────────────────────────────

/// Small pointer between the bell and the first card, so the card reads as
/// attached to the icon it came out of.
class _BellNotch extends StatelessWidget {
  static const double width = 20;
  static const double height = 10;

  final bool visible;

  const _BellNotch({required this.visible});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedScale(
      scale: visible ? 1 : 0,
      alignment: Alignment.bottomCenter,
      duration: Duration(milliseconds: visible ? 520 : 260),
      curve: visible ? Curves.easeOutBack : Curves.easeIn,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 220),
        child: CustomPaint(
          painter: _NotchPainter(
            fill: scheme.surface,
            stroke: scheme.tertiary.withValues(alpha: 0.45),
          ),
        ),
      ),
    );
  }
}

class _NotchPainter extends CustomPainter {
  final Color fill;
  final Color stroke;

  _NotchPainter({required this.fill, required this.stroke});

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, size.height)
      ..lineTo(size.width / 2, 1)
      ..lineTo(size.width, size.height);
    canvas.drawShadow(path, Colors.black.withValues(alpha: 0.5), 3, false);
    canvas.drawPath(path..close(), Paint()..color = fill);
    canvas.drawPath(
      Path()
        ..moveTo(0, size.height)
        ..lineTo(size.width / 2, 1)
        ..lineTo(size.width, size.height),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..strokeJoin = StrokeJoin.round
        ..color = stroke,
    );
  }

  @override
  bool shouldRepaint(_NotchPainter old) =>
      old.fill != fill || old.stroke != stroke;
}

/// Expanding rings drawn around the bell whenever a notification arrives.
class _BellBurst extends StatefulWidget {
  final ValueNotifier<int> trigger;

  const _BellBurst({required this.trigger});

  @override
  State<_BellBurst> createState() => _BellBurstState();
}

class _BellBurstState extends State<_BellBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late int _lastValue = widget.trigger.value;

  @override
  void initState() {
    super.initState();
    widget.trigger.addListener(_onTrigger);
  }

  void _onTrigger() {
    if (widget.trigger.value == _lastValue) return;
    _lastValue = widget.trigger.value;
    _anim.forward(from: 0);
  }

  @override
  void dispose() {
    widget.trigger.removeListener(_onTrigger);
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        if (!_anim.isAnimating) return const SizedBox.shrink();
        return CustomPaint(
          painter: _BurstPainter(progress: _anim.value, color: color),
        );
      },
    );
  }
}

class _BurstPainter extends CustomPainter {
  final double progress;
  final Color color;

  _BurstPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    for (var ring = 0; ring < 2; ring++) {
      final t = ((progress - ring * 0.18) / 0.82).clamp(0.0, 1.0);
      if (t <= 0 || t >= 1) continue;
      final eased = Curves.easeOutCubic.transform(t);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5 * (1 - eased) + 0.5
        ..color = color.withValues(alpha: (1 - eased) * 0.55);
      canvas.drawCircle(center, 20 + eased * 38, paint);
    }
    // Soft glow at the bell itself.
    final glowT = Curves.easeOut.transform(progress);
    canvas.drawCircle(
      center,
      22,
      Paint()..color = color.withValues(alpha: (1 - glowT) * 0.18),
    );
  }

  @override
  bool shouldRepaint(_BurstPainter old) =>
      old.progress != progress || old.color != color;
}

// ─────────────────────────────────────────────────────────────────────────────

/// A single live notification card.
class _InAppNotificationTile extends StatefulWidget {
  final InAppNotificationItem item;

  const _InAppNotificationTile({super.key, required this.item});

  @override
  State<_InAppNotificationTile> createState() => _InAppNotificationTileState();
}

class _InAppNotificationTileState extends State<_InAppNotificationTile>
    with TickerProviderStateMixin {
  final InAppNotificationController _controller =
      InAppNotificationController.instance;

  late final AnimationController _entry = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
    reverseDuration: const Duration(milliseconds: 340),
  );

  /// Counts down how long the card stays; drives the progress bar.
  late final AnimationController _life = AnimationController(
    vsync: this,
    duration: _controller.displayDuration.value,
  );

  // Read eagerly (initState): a lazy `late` initialiser would first run inside
  // _onDismissAll, after the signal was already bumped, and the card would
  // never leave when the panel opens.
  int _dismissSignal = 0;
  bool _leaving = false;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _dismissSignal = _controller.dismissAllSignal.value;
    _controller.dismissAllSignal.addListener(_onDismissAll);
    _life.addStatusListener((status) {
      if (status == AnimationStatus.completed) _leave();
    });
    _entry.forward().whenCompleteOrCancel(() {
      if (mounted && !_leaving && !_hovered) _life.forward();
    });
  }

  void _onDismissAll() {
    if (_controller.dismissAllSignal.value == _dismissSignal) return;
    _dismissSignal = _controller.dismissAllSignal.value;
    _leave();
  }

  Future<void> _leave() async {
    if (_leaving || !mounted) return;
    _leaving = true;
    _life.stop();
    try {
      await _entry.reverse().orCancel;
    } on TickerCanceled {
      // Disposed mid-animation — nothing left to do.
    }
    _controller.remove(widget.item.id);
  }

  void _open() {
    // A login approval request opens the approve dialog itself.
    final raw = widget.item.raw;
    final route = (raw['route_page'] ?? raw['route'])?.toString().trim();
    if (route == NotificationRouter.approvalsRoute) {
      _leave();
      NotificationRouter.openApprovalsNow();
      return;
    }
    final openPanel = _controller.openPanel;
    if (openPanel != null) {
      openPanel();
    } else {
      _leave();
    }
  }

  @override
  void dispose() {
    _controller.dismissAllSignal.removeListener(_onDismissAll);
    _entry.dispose();
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Align (not SizeTransition) so nothing clips the card while it is still
    // small and sitting over the bell.
    return AnimatedBuilder(
      animation: _entry,
      builder: (context, child) {
        final t = _entry.value;
        final forward = _entry.status != AnimationStatus.reverse;
        // Slides down out of the bell on the way in and back up into it on the
        // way out. Space for the card opens at the same pace, so cards already
        // on screen are pushed down smoothly instead of jumping.
        final eased = forward
            ? Curves.easeOutCubic.transform(t)
            : Curves.easeInCubic.transform(t);
        final hidden = 1 - eased;
        final opacity = Curves.easeOut.transform((t / 0.45).clamp(0.0, 1.0));
        return Align(
          alignment: Alignment.topCenter,
          heightFactor: eased,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Opacity(
              opacity: opacity,
              // Whole card height up, a little towards the bell on the right.
              child: FractionalTranslation(
                translation: Offset(0.1 * hidden, -1.0 * hidden),
                child: Transform.scale(
                  scale: 0.9 + 0.1 * eased,
                  alignment: Alignment.topRight,
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          _hovered = true;
          _life.stop();
        },
        onExit: (_) {
          _hovered = false;
          if (!_leaving && _entry.isCompleted) _life.forward();
        },
        // Rasterised once, so sliding it costs a layer move per frame.
        child: RepaintBoundary(
          child: _CardBody(
            item: widget.item,
            life: _life,
            onTap: _open,
            onClose: _leave,
          ),
        ),
      ),
    );
  }
}

class _CardBody extends StatelessWidget {
  final InAppNotificationItem item;
  final Animation<double> life;
  final VoidCallback onTap;
  final VoidCallback onClose;

  const _CardBody({
    required this.item,
    required this.life,
    required this.onTap,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = NotificationCard.colorFor(item.title, scheme);
    final icon = NotificationCard.iconFor(item.title);
    final radius = BorderRadius.circular(16);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.16),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
          BoxShadow(
            color: accent.withValues(alpha: 0.12),
            blurRadius: 18,
            spreadRadius: -4,
          ),
        ],
      ),
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: accent.withValues(alpha: 0.22)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 8, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [accent, accent.withValues(alpha: 0.7)],
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Icon(icon, size: 19, color: Colors.white),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Just now',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: accent,
                                ),
                              ),
                            ],
                          ),
                          if (item.body.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              item.body,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                height: 1.4,
                                color: scheme.onSurface.withValues(alpha: 0.75),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 2),
                    SizedBox(
                      width: 28,
                      height: 28,
                      child: IconButton(
                        onPressed: onClose,
                        padding: EdgeInsets.zero,
                        iconSize: 16,
                        splashRadius: 16,
                        icon: Icon(
                          Icons.close_rounded,
                          color: scheme.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Time remaining before the card leaves on its own.
              AnimatedBuilder(
                animation: life,
                builder: (context, _) => Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: 1 - life.value,
                    child: Container(
                      height: 3,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [accent.withValues(alpha: 0.5), accent],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Dismiss all / View all" row shown under a stack of two or more cards.
class _StackFooter extends StatelessWidget {
  final int count;

  const _StackFooter({required this.count});

  @override
  Widget build(BuildContext context) {
    final controller = InAppNotificationController.instance;
    final scheme = Theme.of(context).colorScheme;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SizeTransition(
          sizeFactor: animation,
          alignment: Alignment.topCenter,
          child: child,
        ),
      ),
      child: count < 2
          ? const SizedBox.shrink(key: ValueKey('none'))
          : Align(
              key: const ValueKey('footer'),
              alignment: Alignment.centerRight,
              // Bottom room so the pill's shadow isn't clipped.
              heightFactor: 1,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Material(
                  color: scheme.surface,
                  elevation: 6,
                  shadowColor: Colors.black.withValues(alpha: 0.2),
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: scheme.outline.withValues(alpha: 0.3),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _FooterButton(
                        label: 'Dismiss all',
                        onTap: controller.dismissAll,
                      ),
                      if (controller.openPanel != null) ...[
                        Container(
                          width: 1,
                          height: 16,
                          color: scheme.outline.withValues(alpha: 0.4),
                        ),
                        _FooterButton(
                          label: 'View all ($count)',
                          emphasized: true,
                          onTap: () => controller.openPanel?.call(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _FooterButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool emphasized;

  const _FooterButton({
    required this.label,
    required this.onTap,
    this.emphasized = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: emphasized ? FontWeight.w700 : FontWeight.w500,
            color: emphasized
                ? scheme.primary
                : scheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }
}
