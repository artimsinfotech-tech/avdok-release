import 'package:avdok/Global/Components/hierarchy_canvas.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(
  List<HierarchyNode> nodes, {
  ValueChanged<String>? onSelect,
  Set<String> draggable = const {},
  String? Function(String, String)? canDrop,
  ValueChanged<String>? onRefused,
  void Function(String, String)? onDrop,
}) => MaterialApp(
  home: Scaffold(
    body: SizedBox(
      width: 1200,
      height: 800,
      child: HierarchyCanvas(
        nodes: nodes,
        onSelect: onSelect ?? (_) {},
        draggableIds: draggable,
        dropBlockReason: canDrop,
        onDropRefused: onRefused,
        onDrop: onDrop,
        nodeBuilder: (context, id, selected) => Center(child: Text('node-$id')),
      ),
    ),
  ),
);

void main() {
  // admin → manager, partner; senior reports to both; junior → senior;
  // x ↔ y is a loop that must not hang the layout.
  final nodes = [
    const HierarchyNode(id: 'admin', parentIds: []),
    const HierarchyNode(id: 'manager', parentIds: ['admin']),
    const HierarchyNode(id: 'partner', parentIds: ['admin']),
    const HierarchyNode(id: 'senior', parentIds: ['manager', 'partner']),
    const HierarchyNode(id: 'junior', parentIds: ['senior']),
    const HierarchyNode(id: 'x', parentIds: ['y']),
    const HierarchyNode(id: 'y', parentIds: ['x']),
  ];

  testWidgets('lays out layers, multi-parent nodes and loops', (tester) async {
    await tester.pumpWidget(_app(nodes));
    await tester.pumpAndSettle();

    Offset at(String id) => tester.getCenter(find.text('node-$id'));
    expect(at('manager').dy, greaterThan(at('admin').dy));
    expect(at('manager').dy, at('partner').dy);
    expect(at('senior').dy, greaterThan(at('manager').dy));
    expect(at('junior').dy, greaterThan(at('senior').dy));
    // Siblings never overlap.
    expect((at('manager').dx - at('partner').dx).abs(), greaterThan(100));
    // The two-parent node sits between its parents.
    final lo = [
      at('manager').dx,
      at('partner').dx,
    ].reduce((a, b) => a < b ? a : b);
    final hi = [
      at('manager').dx,
      at('partner').dx,
    ].reduce((a, b) => a > b ? a : b);
    expect(at('senior').dx, inInclusiveRange(lo, hi));
    expect(find.text('node-x'), findsOneWidget);
  });

  testWidgets('tap selects; a live update re-lays out', (tester) async {
    String? picked;
    await tester.pumpWidget(_app(nodes, onSelect: (id) => picked = id));
    await tester.pumpAndSettle();
    await tester.tap(find.text('node-partner'));
    expect(picked, 'partner');

    // junior moves under partner directly.
    final updated = [
      for (final n in nodes)
        n.id == 'junior'
            ? const HierarchyNode(id: 'junior', parentIds: ['partner'])
            : n,
    ];
    await tester.pumpWidget(_app(updated, onSelect: (id) => picked = id));
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text('node-junior')).dy,
      tester.getCenter(find.text('node-senior')).dy,
    );
  });

  group('long-press drag to re-assign', () {
    // Loop rule like the pages use: not onto yourself or anyone below you.
    final below = {
      'manager': {'senior', 'junior'},
      'partner': {'senior', 'junior'},
      'senior': {'junior'},
    };
    String? canDrop(String dragged, String target) =>
        (below[dragged]?.contains(target) ?? false)
        ? '$target is under $dragged'
        : null;

    Future<void> drag(
      WidgetTester tester,
      String from,
      String to, {
      bool hold = true,
    }) async {
      // Read positions first: once lifted, the dragged label shows twice
      // (the box left behind and the copy under the finger).
      final start = tester.getCenter(find.text('node-$from'));
      final end = tester.getCenter(find.text('node-$to'));
      final g = await tester.startGesture(start);
      if (hold) await tester.pump(const Duration(milliseconds: 500));
      // Several small moves, like a real finger / mouse.
      for (var i = 1; i <= 10; i++) {
        await g.moveTo(Offset.lerp(start, end, i / 10)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pump(const Duration(seconds: 2));
    }

    testWidgets('dropping on a valid box reports it', (tester) async {
      final drops = <String>[];
      await tester.pumpWidget(
        _app(
          nodes,
          draggable: {'junior', 'senior', 'manager', 'partner'},
          canDrop: canDrop,
          onDrop: (a, b) => drops.add('$a>$b'),
        ),
      );
      await tester.pumpAndSettle();
      await drag(tester, 'junior', 'partner');
      expect(drops, ['junior>partner']);
    });

    testWidgets('dropping on someone below is refused', (tester) async {
      final drops = <String>[];
      final refused = <String>[];
      await tester.pumpWidget(
        _app(
          nodes,
          draggable: {'manager'},
          canDrop: canDrop,
          onDrop: (a, b) => drops.add('$a>$b'),
          onRefused: refused.add,
        ),
      );
      await tester.pumpAndSettle();
      await drag(tester, 'manager', 'junior');
      expect(drops, isEmpty);
      // Letting go on a blocked box says why.
      expect(refused, ['junior is under manager']);
    });

    testWidgets('a quick drag pans instead of re-assigning', (tester) async {
      final drops = <String>[];
      await tester.pumpWidget(
        _app(
          nodes,
          draggable: {'junior'},
          canDrop: canDrop,
          onDrop: (a, b) => drops.add('$a>$b'),
        ),
      );
      await tester.pumpAndSettle();
      final before = tester.getCenter(find.text('node-admin'));
      await drag(tester, 'junior', 'partner', hold: false);
      expect(drops, isEmpty);
      expect(tester.getCenter(find.text('node-admin')), isNot(before));
    });
  });

  testWidgets('re-assign dialog shows from/to and returns the choice', (
    tester,
  ) async {
    ReparentChoice? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  result = await showReparentDialog(
                    context,
                    name: 'Asha',
                    targetName: 'Ravi',
                    currentParentNames: const ['Admin'],
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Change reporting line'), findsOneWidget);
    expect(find.text('FROM · reports to now'), findsOneWidget);
    expect(find.text('TO · will report to'), findsOneWidget);
    // Default "move": TO holds only Ravi.
    expect(find.text('Admin'), findsOneWidget); // FROM only
    expect(find.text('Confirm move'), findsOneWidget);

    // "Also report to": TO keeps Admin and adds Ravi.
    // The body scrolls on small screens: bring the option into view first.
    await tester.ensureVisible(find.text('Also report to Ravi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Also report to Ravi'));
    await tester.pumpAndSettle();
    expect(find.text('Admin'), findsNWidgets(2));
    await tester.tap(find.text('Add manager'));
    await tester.pumpAndSettle();
    expect(result, ReparentChoice.add);
  });
}
