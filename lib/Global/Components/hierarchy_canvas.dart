import 'dart:async' show scheduleMicrotask;
import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:material_ui/material_ui.dart';

/// One box in a [HierarchyCanvas]: its id and the ids of the boxes above it.
/// Several parents are allowed; parents not in the canvas are ignored.
class HierarchyNode {
  const HierarchyNode({
    required this.id,
    required this.parentIds,
    this.selectable = true,
  });

  final String id;
  final List<String> parentIds;

  /// A node that is shown but cannot be selected (e.g. the global Admin
  /// designation at the top of the tree).
  final bool selectable;
}

/// A pannable, zoomable org-chart canvas.
///
/// It rebuilds from whatever [nodes] it is given, so feeding it from a live
/// stream keeps it current; the view (pan / zoom) is kept across updates.
///
/// The graph is laid out in layers (a node sits one layer below its lowest
/// parent), connectors are drawn as curves from each parent to each child, and
/// the background is a dotted mesh that moves and scales with the view.
/// Tapping a node calls [onSelect]; the connectors of [selectedId] are
/// highlighted.
class HierarchyCanvas extends StatefulWidget {
  const HierarchyCanvas({
    super.key,
    required this.nodes,
    required this.nodeBuilder,
    required this.onSelect,
    this.selectedId,
    this.dimmedIds = const {},
    this.nodeSize = const Size(230, 76),
    this.horizontalGap = 36,
    this.verticalGap = 84,
    this.emptyText = 'Nothing to show yet',
    this.draggableIds = const {},
    this.dropBlockReason,
    this.onDrop,
    this.onDropRefused,
  });

  /// Nodes in a sensible reading order (it decides the order of siblings).
  final List<HierarchyNode> nodes;
  final Widget Function(BuildContext context, String id, bool selected)
  nodeBuilder;
  final ValueChanged<String> onSelect;
  final String? selectedId;

  /// Nodes drawn faded (e.g. not matching a search).
  final Set<String> dimmedIds;
  final Size nodeSize;
  final double horizontalGap;
  final double verticalGap;
  final String emptyText;

  /// Nodes that can be long-pressed and dragged onto another node (to
  /// re-assign who they report to). Dragging is off when [onDrop] is null.
  final Set<String> draggableIds;

  /// Why [dragged] may not be dropped on [target] (e.g. someone below it,
  /// which would make a loop), or null when the drop is allowed. Blocked
  /// boxes fade while dragging, turn red on hover and the hint shows why.
  final String? Function(String dragged, String target)? dropBlockReason;

  /// [dragged] was dropped on [target].
  final void Function(String dragged, String target)? onDrop;

  /// A box was let go over a blocked target; [reason] says why.
  final ValueChanged<String>? onDropRefused;

  @override
  State<HierarchyCanvas> createState() => _HierarchyCanvasState();
}

class _HierarchyCanvasState extends State<HierarchyCanvas>
    with TickerProviderStateMixin {
  static const double _padding = 48;
  static const double _minScale = 0.2;
  static const double _maxScale = 2.5;

  final TransformationController _controller = TransformationController();
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
  );
  Animation<Matrix4>? _matrixAnim;

  _Layout? _layout;
  String? _layoutKey;
  bool _fitted = false;
  Size _viewport = Size.zero;

  /// Node being dragged (long-press re-assign), to light up drop targets.
  String? _dragging;

  bool get _dragEnabled => widget.onDrop != null;

  /// Box the dragged one is over right now (accepting or not).
  String? _overId;

  String? _blockReason(String dragged, String target) => dragged == target
      ? 'Cannot report to itself'
      : widget.dropBlockReason?.call(dragged, target);

  bool _canDrop(String dragged, String target) =>
      _blockReason(dragged, target) == null;

  /// Live updates: nodes glide from where they were ([_from]) to the new
  /// layout, edges follow the same in-between positions.
  late final AnimationController _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    value: 1,
  );
  Map<String, Offset> _from = const {};

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      final a = _matrixAnim;
      if (a != null) _controller.value = a.value;
    });
    _relayout();
  }

  @override
  void didUpdateWidget(HierarchyCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = _layout == null ? null : _shownPositions();
    if (_relayout() && before != null) {
      _from = before;
      _move.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _move.dispose();
    _anim.dispose();
    _controller.dispose();
    super.dispose();
  }

  // ─── layout ────────────────────────────────────────────────────────────
  /// Recomputes the layout if the graph changed; true when it did.
  bool _relayout() {
    final key = [
      widget.nodeSize.width,
      widget.nodeSize.height,
      for (final n in widget.nodes) '${n.id}<${n.parentIds.join(',')}',
    ].join('|');
    if (_layout != null && key == _layoutKey) return false;
    _layout = _Layout.compute(
      widget.nodes,
      nodeSize: widget.nodeSize,
      hGap: widget.horizontalGap,
      vGap: widget.verticalGap,
      padding: _padding,
    );
    _layoutKey = key;
    return true;
  }

  Map<String, Offset> _shownPositions() {
    final target = _layout!.positions;
    if (_move.value >= 1 || _from.isEmpty) return target;
    final t = Curves.easeOutCubic.transform(_move.value);
    return {
      for (final e in target.entries)
        e.key: Offset.lerp(_from[e.key] ?? e.value, e.value, t)!,
    };
  }

  // ─── view helpers ──────────────────────────────────────────────────────
  void _animateTo(Matrix4 target) {
    _matrixAnim = Matrix4Tween(
      begin: _controller.value.clone(),
      end: target,
    ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    _anim
      ..reset()
      ..forward();
  }

  static Matrix4 _matrix(double scale, double tx, double ty) =>
      Matrix4.diagonal3Values(scale, scale, 1)..setTranslationRaw(tx, ty, 0);

  void _fit({bool animate = true}) {
    final layout = _layout;
    if (layout == null || _viewport.isEmpty) return;
    final s = math
        .min(
          math.min(
            _viewport.width / layout.size.width,
            _viewport.height / layout.size.height,
          ),
          1.0,
        )
        .clamp(_minScale, _maxScale);
    final tx = (_viewport.width - layout.size.width * s) / 2;
    final ty = math.max((_viewport.height - layout.size.height * s) / 2, 0.0);
    final m = _matrix(s, tx, ty);
    animate ? _animateTo(m) : _controller.value = m;
  }

  void _zoom(double factor) {
    final m = _controller.value;
    final s = m.getMaxScaleOnAxis();
    final t = m.getTranslation();
    final ns = (s * factor).clamp(_minScale, _maxScale);
    final f = ns / s;
    final cx = _viewport.width / 2;
    final cy = _viewport.height / 2;
    _animateTo(_matrix(ns, f * (t.x - cx) + cx, f * (t.y - cy) + cy));
  }

  void _centerOnSelected() {
    final layout = _layout;
    final id = widget.selectedId;
    final pos = id == null ? null : layout?.positions[id];
    if (pos == null) return;
    final s = _controller.value.getMaxScaleOnAxis();
    final c =
        pos + Offset(widget.nodeSize.width / 2, widget.nodeSize.height / 2);
    _animateTo(
      _matrix(
        s,
        _viewport.width / 2 - c.dx * s,
        _viewport.height / 2 - c.dy * s,
      ),
    );
  }

  /// A node: tap to select; with dragging on, it is also a drop target and
  /// (if in [HierarchyCanvas.draggableIds]) can be long-pressed and dragged.
  Widget _buildNode(BuildContext context, HierarchyNode n) {
    final Widget plain = MouseRegion(
      cursor: n.selectable
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: n.selectable ? () => widget.onSelect(n.id) : null,
        child: widget.nodeBuilder(context, n.id, n.id == widget.selectedId),
      ),
    );
    if (!_dragEnabled) return plain;

    final cs = Theme.of(context).colorScheme;
    // Separate finals: the builder below must close over the plain box, not
    // over a variable later re-pointed at the drop target itself (that
    // recursion overflows the stack).
    final Widget target = DragTarget<String>(
      onWillAcceptWithDetails: (d) => _canDrop(d.data, n.id),
      onAcceptWithDetails: (d) => widget.onDrop!(d.data, n.id),
      // Called whether or not the drop would be accepted: tracks what is
      // under the pointer, to explain a blocked target.
      onMove: (_) {
        if (_overId != n.id) setState(() => _overId = n.id);
      },
      // Cleared a moment later: on release Flutter leaves every target
      // before onDragEnd, which still needs to know where it was let go.
      onLeave: (_) => scheduleMicrotask(() {
        if (mounted && _overId == n.id) setState(() => _overId = null);
      }),
      builder: (context, candidates, rejected) {
        final dragging = _dragging;
        final hovering = candidates.isNotEmpty;
        final invalid =
            rejected.isNotEmpty ||
            (dragging != null && dragging != n.id && !_canDrop(dragging, n.id));
        final available = dragging != null && dragging != n.id && !invalid;
        final Color? ring = hovering
            ? cs.primary
            : invalid && rejected.isNotEmpty
            ? cs.error
            : available
            ? cs.primary.withValues(alpha: 0.45)
            : null;
        return AnimatedScale(
          duration: const Duration(milliseconds: 150),
          scale: hovering ? 1.05 : 1,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 150),
            // While dragging, boxes that cannot take the drop step back.
            opacity: dragging != null && dragging != n.id && invalid ? 0.45 : 1,
            child: Container(
              foregroundDecoration: ring == null
                  ? null
                  : BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: ring, width: hovering ? 3 : 2),
                    ),
              child: plain,
            ),
          ),
        );
      },
    );

    if (!widget.draggableIds.contains(n.id)) return target;
    return LongPressDraggable<String>(
      data: n.id,
      delay: const Duration(milliseconds: 350),
      hapticFeedbackOnStart: true,
      onDragStarted: () => setState(() => _dragging = n.id),
      onDragEnd: (details) {
        final over = _overId;
        if (mounted) {
          setState(() {
            _dragging = null;
            _overId = null;
          });
        }
        if (!details.wasAccepted && over != null && over != n.id) {
          final reason = _blockReason(n.id, over);
          if (reason != null) widget.onDropRefused?.call(reason);
        }
      },
      feedback: _DragGhost(
        controller: _controller,
        size: widget.nodeSize,
        child: widget.nodeBuilder(context, n.id, true),
      ),
      childWhenDragging: Opacity(opacity: 0.3, child: plain),
      child: target,
    );
  }

  /// Hint while dragging: why the box under the pointer is blocked, or
  /// where to drop.
  ({String text, bool blocked})? get _dragHint {
    final dragging = _dragging;
    if (dragging == null) return null;
    final over = _overId;
    if (over != null && over != dragging) {
      final reason = _blockReason(dragging, over);
      if (reason != null) return (text: reason, blocked: true);
    }
    return (text: 'Drop on the new manager', blocked: false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final platform = Theme.of(context).platform;
    final touch =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final hint = [
      touch ? 'Pinch to zoom' : 'Scroll to zoom',
      if (_dragEnabled) 'Hold a box to re-assign' else 'Drag to move',
    ].join(' · ');
    final dragHint = _dragHint;
    final hintColor = dragHint?.blocked == true
        ? cs.error
        : cs.onSurfaceVariant;

    if (widget.nodes.isEmpty) {
      return Center(
        child: Text(
          widget.emptyText,
          style: text.bodyMedium?.copyWith(
            color: cs.primary.withValues(alpha: 0.3),
          ),
        ),
      );
    }

    final layout = _layout!;

    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = constraints.biggest;
        // Fit once. Later data changes (live updates) keep the user's view;
        // nodes animate to their new places instead.
        if (!_fitted && !_viewport.isEmpty) {
          _fitted = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _fit(animate: false);
          });
        }

        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            children: [
              // Dotted mesh that follows pan / zoom.
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _MeshPainter(
                      controller: _controller,
                      dot: cs.onSurface.withValues(alpha: 0.13),
                      line: cs.onSurface.withValues(alpha: 0.045),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: InteractiveViewer(
                  transformationController: _controller,
                  constrained: false,
                  minScale: _minScale,
                  maxScale: _maxScale,
                  boundaryMargin: const EdgeInsets.all(double.infinity),
                  child: AnimatedBuilder(
                    animation: _move,
                    builder: (context, _) {
                      final shown = _shownPositions();
                      return SizedBox(
                        width: layout.size.width,
                        height: layout.size.height,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _EdgePainter(
                                  positions: shown,
                                  parents: layout.parents,
                                  nodeSize: widget.nodeSize,
                                  selectedId: widget.selectedId,
                                  edge: cs.onSurfaceVariant.withValues(
                                    alpha: 0.35,
                                  ),
                                  highlight: cs.primary,
                                ),
                              ),
                            ),
                            for (final n in widget.nodes)
                              if (shown[n.id] case final pos?)
                                Positioned(
                                  key: ValueKey(n.id),
                                  left: pos.dx,
                                  top: pos.dy,
                                  width: widget.nodeSize.width,
                                  height: widget.nodeSize.height,
                                  child: AnimatedOpacity(
                                    duration: const Duration(milliseconds: 180),
                                    opacity: widget.dimmedIds.contains(n.id)
                                        ? 0.3
                                        : 1,
                                    child: _buildNode(context, n),
                                  ),
                                ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
              // Hint
              Positioned(
                left: 12,
                top: 12,
                child: _Pill(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        dragHint?.blocked == true
                            ? Icons.block_rounded
                            : Icons.pan_tool_alt_outlined,
                        size: 14,
                        color: hintColor,
                      ),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: math.max(120, _viewport.width - 60),
                        ),
                        child: Text(
                          dragHint?.text ?? hint,
                          style: text.labelSmall?.copyWith(
                            color: hintColor,
                            fontWeight: dragHint?.blocked == true
                                ? FontWeight.w700
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Controls
              Positioned(
                right: 12,
                bottom: 12,
                child: _Pill(
                  padding: const EdgeInsets.all(4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _ControlButton(
                        icon: Icons.add_rounded,
                        tooltip: 'Zoom in',
                        onTap: () => _zoom(1.25),
                      ),
                      _ControlButton(
                        icon: Icons.remove_rounded,
                        tooltip: 'Zoom out',
                        onTap: () => _zoom(0.8),
                      ),
                      const SizedBox(height: 2),
                      _ControlButton(
                        icon: Icons.fit_screen_outlined,
                        tooltip: 'Fit to screen',
                        onTap: _fit,
                      ),
                      if (widget.selectedId != null)
                        _ControlButton(
                          icon: Icons.my_location_rounded,
                          tooltip: 'Go to selected',
                          onTap: _centerOnSelected,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ─── layout algorithm ────────────────────────────────────────────────────
class _Layout {
  _Layout(this.positions, this.parents, this.size);

  /// Top-left of each node.
  final Map<String, Offset> positions;

  /// Parents present in the canvas, per node.
  final Map<String, List<String>> parents;
  final Size size;

  static _Layout compute(
    List<HierarchyNode> nodes, {
    required Size nodeSize,
    required double hGap,
    required double vGap,
    required double padding,
  }) {
    final order = <String, int>{};
    for (var i = 0; i < nodes.length; i++) {
      order.putIfAbsent(nodes[i].id, () => i);
    }
    final parents = <String, List<String>>{
      for (final n in nodes)
        n.id: [
          for (final p in n.parentIds.toSet())
            if (p != n.id && order.containsKey(p)) p,
        ],
    };
    final children = <String, List<String>>{};
    parents.forEach((c, ps) {
      for (final p in ps) {
        children.putIfAbsent(p, () => []).add(c);
      }
    });

    // Layer = longest path from a root; edges closing a loop are ignored.
    final depth = <String, int>{};
    final onStack = <String>{};
    int depthOf(String id) {
      final known = depth[id];
      if (known != null) return known;
      if (!onStack.add(id)) return -1;
      var d = 0;
      for (final p in parents[id]!) {
        final pd = depthOf(p);
        if (pd >= 0) d = math.max(d, pd + 1);
      }
      onStack.remove(id);
      return depth[id] = d;
    }

    for (final id in order.keys) {
      depthOf(id);
    }
    final layerCount = depth.values.fold(0, math.max) + 1;
    final layers = List.generate(layerCount, (_) => <String>[]);
    for (final id in order.keys) {
      layers[depth[id]!].add(id);
    }

    final step = nodeSize.width + hGap;
    final x = <String, double>{};

    // Places [layer] (already ordered) as close to [desired] as possible
    // while keeping order and spacing.
    void place(List<String> layer, Map<String, double> desired) {
      if (layer.isEmpty) return;
      final xs = <double>[];
      for (var i = 0; i < layer.length; i++) {
        final want = desired[layer[i]]!;
        xs.add(i == 0 ? want : math.max(want, xs[i - 1] + step));
      }
      var shift = 0.0;
      for (var i = 0; i < layer.length; i++) {
        shift += desired[layer[i]]! - xs[i];
      }
      shift /= layer.length;
      for (var i = 0; i < layer.length; i++) {
        x[layer[i]] = xs[i] + shift;
      }
    }

    double mean(Iterable<double> v) =>
        v.isEmpty ? 0 : v.reduce((a, b) => a + b) / v.length;

    // First placement, top-down: children under the mean of their parents.
    for (var i = 0; i < layers[0].length; i++) {
      x[layers[0][i]] = i * step;
    }
    for (var l = 1; l < layerCount; l++) {
      final desired = <String, double>{
        for (final id in layers[l])
          id: mean([
            for (final p in parents[id]!)
              if (x[p] != null) x[p]!,
          ]),
      };
      layers[l].sort((a, b) {
        final c = desired[a]!.compareTo(desired[b]!);
        return c != 0 ? c : order[a]!.compareTo(order[b]!);
      });
      place(layers[l], desired);
    }

    // Refine: parents over their children, then children under parents.
    for (var iter = 0; iter < 3; iter++) {
      for (var l = layerCount - 2; l >= 0; l--) {
        final desired = <String, double>{
          for (final id in layers[l])
            id: (children[id]?.isNotEmpty ?? false)
                ? mean(children[id]!.map((c) => x[c]!))
                : x[id]!,
        };
        place(layers[l], desired);
      }
      for (var l = 1; l < layerCount; l++) {
        final desired = <String, double>{
          for (final id in layers[l])
            id: parents[id]!.isEmpty
                ? x[id]!
                : mean(parents[id]!.map((p) => x[p]!)),
        };
        place(layers[l], desired);
      }
    }

    final minX = x.values.fold(double.infinity, math.min);
    final maxX = x.values.fold(-double.infinity, math.max);
    final positions = <String, Offset>{
      for (final id in order.keys)
        id: Offset(
          x[id]! - minX + padding,
          depth[id]! * (nodeSize.height + vGap) + padding,
        ),
    };
    final size = Size(
      maxX - minX + nodeSize.width + padding * 2,
      layerCount * nodeSize.height + (layerCount - 1) * vGap + padding * 2,
    );
    return _Layout(positions, parents, size);
  }
}

// ─── painters ────────────────────────────────────────────────────────────
class _EdgePainter extends CustomPainter {
  _EdgePainter({
    required this.positions,
    required this.parents,
    required this.nodeSize,
    required this.selectedId,
    required this.edge,
    required this.highlight,
  });

  final Map<String, Offset> positions;
  final Map<String, List<String>> parents;
  final Size nodeSize;
  final String? selectedId;
  final Color edge;
  final Color highlight;

  @override
  void paint(Canvas canvas, Size size) {
    final normal = Paint()
      ..color = edge
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final strong = Paint()
      ..color = highlight
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4;
    final dotNormal = Paint()..color = edge;
    final dotStrong = Paint()..color = highlight;

    // Highlighted edges last, so they sit on top.
    final later = <(Path, Offset)>[];
    parents.forEach((child, ps) {
      final c = positions[child];
      if (c == null) return;
      for (final p in ps) {
        final pp = positions[p];
        if (pp == null) continue;
        final start = pp + Offset(nodeSize.width / 2, nodeSize.height);
        final end = c + Offset(nodeSize.width / 2, 0);
        final midY = (start.dy + end.dy) / 2;
        final path = Path()
          ..moveTo(start.dx, start.dy)
          ..cubicTo(start.dx, midY, end.dx, midY, end.dx, end.dy);
        if (child == selectedId || p == selectedId) {
          later.add((path, end));
        } else {
          canvas.drawPath(path, normal);
          canvas.drawCircle(end, 3, dotNormal);
        }
      }
    });
    for (final (path, end) in later) {
      canvas.drawPath(path, strong);
      canvas.drawCircle(end, 3.5, dotStrong);
    }
  }

  @override
  bool shouldRepaint(_EdgePainter old) =>
      !identical(old.positions, positions) ||
      old.selectedId != selectedId ||
      old.edge != edge ||
      old.highlight != highlight;
}

class _MeshPainter extends CustomPainter {
  _MeshPainter({
    required this.controller,
    required this.dot,
    required this.line,
  }) : super(repaint: controller);

  final TransformationController controller;
  final Color dot;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final m = controller.value;
    final s = m.getMaxScaleOnAxis();
    final t = m.getTranslation();
    var spacing = 24 * s;
    while (spacing < 12) {
      spacing *= 2;
    }
    final major = spacing * 5;

    double start(double offset, double step) => offset % step - step;

    final linePaint = Paint()
      ..color = line
      ..strokeWidth = 1;
    for (var x = start(t.x, major); x < size.width; x += major) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);
    }
    for (var y = start(t.y, major); y < size.height; y += major) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }

    final points = <Offset>[];
    for (var x = start(t.x, spacing); x < size.width; x += spacing) {
      for (var y = start(t.y, spacing); y < size.height; y += spacing) {
        points.add(Offset(x, y));
      }
    }
    canvas.drawPoints(
      PointMode.points,
      points,
      Paint()
        ..color = dot
        ..strokeWidth = math.max(1.6, 2 * math.min(s, 1.2))
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_MeshPainter old) => old.dot != dot || old.line != line;
}

// ─── small chrome ────────────────────────────────────────────────────────
/// The box that follows the pointer while dragging, drawn at the canvas's
/// current zoom so it matches the box that was picked up.
class _DragGhost extends StatelessWidget {
  const _DragGhost({
    required this.controller,
    required this.size,
    required this.child,
  });

  final TransformationController controller;
  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final s = controller.value.getMaxScaleOnAxis();
    return Material(
      color: Colors.transparent,
      child: SizedBox(
        width: size.width * s,
        height: size.height * s,
        child: FittedBox(
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: Transform.rotate(
              angle: -0.03,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.25),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What to do after a box was dropped on a new manager.
enum ReparentChoice {
  /// Report only to the new manager.
  move,

  /// Keep the current managers and add the new one.
  add,
}

/// Asks how [name] should report to [targetName] after a drag-and-drop.
/// Shows the move as From (current parents) → To (the result for the chosen
/// option). "Also report to" is offered only when [allowAdd] (they already
/// report to someone else). Null when cancelled.
Future<ReparentChoice?> showReparentDialog(
  BuildContext context, {
  required String name,
  required String targetName,
  required List<String> currentParentNames,
  bool allowAdd = true,
  bool isDesignation = false,
}) {
  return showDialog<ReparentChoice>(
    context: context,
    builder: (ctx) => _ReparentDialog(
      name: name,
      targetName: targetName,
      currentParentNames: currentParentNames,
      allowAdd: allowAdd,
      isDesignation: isDesignation,
    ),
  );
}

class _ReparentDialog extends StatefulWidget {
  const _ReparentDialog({
    required this.name,
    required this.targetName,
    required this.currentParentNames,
    required this.allowAdd,
    required this.isDesignation,
  });

  final String name;
  final String targetName;
  final List<String> currentParentNames;
  final bool allowAdd;
  final bool isDesignation;

  @override
  State<_ReparentDialog> createState() => _ReparentDialogState();
}

class _ReparentDialogState extends State<_ReparentDialog> {
  ReparentChoice _choice = ReparentChoice.move;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final itemIcon = widget.isDesignation
        ? Icons.assignment_ind_outlined
        : Icons.person_outline_rounded;
    final current = widget.currentParentNames;
    final result = _choice == ReparentChoice.move
        ? [widget.targetName]
        : [...current, widget.targetName];
    final divider = BorderSide(color: cs.outline.withValues(alpha: 0.6));

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      backgroundColor: cs.surface,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Header ─────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 8, 16),
              decoration: BoxDecoration(border: Border(bottom: divider)),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.account_tree_outlined,
                      color: cs.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Change reporting line',
                          style: text.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.isDesignation
                              ? 'Who this designation reports to'
                              : 'Who this employee reports to',
                          style: text.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),

            // ── Body ───────────────────────────────────────────────────
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Who is moving
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 18,
                          backgroundColor: cs.primary.withValues(alpha: 0.12),
                          child: Icon(itemIcon, size: 18, color: cs.primary),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                'Moving to ${widget.targetName}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // From → To
                    _FlowBox(
                      label: 'FROM · reports to now',
                      names: current,
                      emptyText: 'No one (not assigned)',
                      highlight: const {},
                      accent: cs.onSurfaceVariant,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: cs.primary,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.arrow_downward_rounded,
                            size: 16,
                            color: cs.onPrimary,
                          ),
                        ),
                      ),
                    ),
                    _FlowBox(
                      label: 'TO · will report to',
                      names: result,
                      emptyText: '',
                      highlight: {widget.targetName},
                      accent: cs.primary,
                    ),

                    if (widget.allowAdd) ...[
                      const SizedBox(height: 18),
                      Text(
                        'How should the change apply?',
                        style: text.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _ChoiceTile(
                        selected: _choice == ReparentChoice.move,
                        icon: Icons.swap_vert_rounded,
                        title: 'Move under ${widget.targetName}',
                        subtitle: 'Replaces ${current.join(', ')}',
                        onTap: () =>
                            setState(() => _choice = ReparentChoice.move),
                      ),
                      const SizedBox(height: 8),
                      _ChoiceTile(
                        selected: _choice == ReparentChoice.add,
                        icon: Icons.add_link_rounded,
                        title: 'Also report to ${widget.targetName}',
                        subtitle: 'Keeps ${current.join(', ')} as well',
                        onTap: () =>
                            setState(() => _choice = ReparentChoice.add),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // ── Footer ─────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: BoxDecoration(border: Border(top: divider)),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(context, _choice),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: Text(
                        _choice == ReparentChoice.move
                            ? 'Confirm move'
                            : 'Add manager',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A "FROM" / "TO" box listing manager names as chips.
class _FlowBox extends StatelessWidget {
  const _FlowBox({
    required this.label,
    required this.names,
    required this.emptyText,
    required this.highlight,
    required this.accent,
  });

  final String label;
  final List<String> names;
  final String emptyText;

  /// Names shown as the new link (filled chip).
  final Set<String> highlight;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: text.labelSmall?.copyWith(
              color: accent,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 8),
          if (names.isEmpty)
            Text(
              emptyText,
              style: text.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
                fontStyle: FontStyle.italic,
              ),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final n in names)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: highlight.contains(n) ? cs.primary : cs.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: highlight.contains(n)
                            ? cs.primary
                            : cs.outline.withValues(alpha: 0.9),
                      ),
                    ),
                    child: Text(
                      n,
                      style: text.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: highlight.contains(n)
                            ? cs.onPrimary
                            : cs.onSurface,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// A selectable option card (radio-style).
class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected
              ? cs.primary.withValues(alpha: 0.07)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? cs.primary : cs.outline.withValues(alpha: 0.9),
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: selected ? cs.primary : cs.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: text.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: selected ? cs.primary : cs.outline,
            ),
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: cs.surface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outline.withValues(alpha: 0.8)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, size: 18, color: cs.onSurface),
        ),
      ),
    );
  }
}

/// A segmented "General | Hierarchy" switch used above the lists.
class HierarchyViewSwitch extends StatelessWidget {
  const HierarchyViewSwitch({
    super.key,
    required this.hierarchy,
    required this.onChanged,
  });

  final bool hierarchy;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    Widget tab(String label, IconData icon, bool value) {
      final selected = hierarchy == value;
      return Expanded(
        child: GestureDetector(
          onTap: () => onChanged(value),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                color: selected ? cs.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: selected ? cs.onPrimary : cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: text.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: selected ? cs.onPrimary : cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outline.withValues(alpha: 0.8)),
      ),
      child: Row(
        children: [
          tab('General', Icons.view_agenda_outlined, false),
          tab('Hierarchy', Icons.account_tree_outlined, true),
        ],
      ),
    );
  }
}
