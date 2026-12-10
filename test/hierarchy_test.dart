import 'package:avdok/services/hierarchy.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, List<String>> _apply(
  Map<String, List<String>> parents,
  List<ReparentChange> changes,
) => {...parents, for (final c in changes) c.id: c.parents};

void main() {
  group('decodeIdList', () {
    test('accepts JSON lists, empty values and bare legacy ids', () {
      expect(decodeIdList(null), isEmpty);
      expect(decodeIdList(''), isEmpty);
      expect(decodeIdList('[]'), isEmpty);
      expect(decodeIdList('["a","b"]'), ['a', 'b']);
      expect(decodeIdList('abc-123'), ['abc-123']);
      expect(decodeIdList('[not json'), isEmpty);
    });

    test('idListToDrift normalises server lists', () {
      expect(idListToDrift(['a', 'a', 'b']), '["a","b"]');
      expect(idListToDrift(null), '[]');
      expect(idListToDrift('x'), '["x"]');
    });
  });

  group('ParentGraph', () {
    final g = ParentGraph({
      'admin': [],
      'partner': ['admin'],
      'manager': ['admin'],
      'senior': ['manager', 'partner'],
      'junior': ['senior'],
    });

    test('ancestors follow every parent', () {
      expect(g.ancestorsOf('junior'), {'senior', 'manager', 'partner', 'admin'});
    });

    test('descendants follow every child', () {
      expect(g.descendantsOf('partner'), {'senior', 'junior'});
      expect(g.descendantsOf('admin'), {
        'partner',
        'manager',
        'senior',
        'junior',
      });
    });

    test('a loop does not hang', () {
      final loop = ParentGraph({
        'a': ['b'],
        'b': ['a'],
      });
      expect(loop.ancestorsOf('a'), {'b'});
    });
  });

  group('labelWithParents', () {
    test('no parents or only unknown parents: just the name', () {
      expect(labelWithParents('Asha', const []), 'Asha');
      expect(labelWithParents('Asha', const [null, '']), 'Asha');
    });
    test('known parents are listed, unknown ones dropped', () {
      expect(labelWithParents('Asha', const ['Ravi', null, 'Mina']),
          'Asha  (Ravi, Mina)');
    });
  });

  group('computeChildChanges', () {
    test('adding a Manager under Admin moves the ticked people off Admin', () {
      final parents = {
        'admin': <String>[],
        'assoc1': ['admin'],
        'assoc2': ['admin'],
        'clerk': ['admin'],
      };
      final changes = computeChildChanges(
        nodeId: 'manager',
        newParents: ['admin'],
        oldChildren: const {},
        newChildren: {'assoc1', 'assoc2'},
        graph: ParentGraph(parents),
      );
      final after = _apply(parents, changes);
      expect(after['assoc1'], ['manager']);
      expect(after['assoc2'], ['manager']);
      expect(after.containsKey('clerk'), isTrue);
      expect(after['clerk'], ['admin']); // not ticked: unchanged
    });

    test('an unrelated second parent is kept', () {
      final parents = {
        'admin': <String>[],
        'partner': ['admin'],
        'assoc': ['admin', 'partner'],
      };
      final changes = computeChildChanges(
        nodeId: 'manager',
        newParents: ['admin'],
        oldChildren: const {},
        newChildren: {'assoc'},
        graph: ParentGraph(parents),
      );
      expect(changes.single.parents, ['partner', 'manager']);
    });

    test('unticking a child that only reported here moves it up', () {
      final parents = {
        'admin': <String>[],
        'manager': ['admin'],
        'assoc': ['manager'],
      };
      final changes = computeChildChanges(
        nodeId: 'manager',
        newParents: ['admin'],
        oldChildren: {'assoc'},
        newChildren: const {},
        graph: ParentGraph(parents),
      );
      expect(changes.single.id, 'assoc');
      expect(changes.single.parents, ['admin']);
    });

    test('unticking keeps the other parents', () {
      final parents = {
        'admin': <String>[],
        'manager': ['admin'],
        'partner': ['admin'],
        'assoc': ['manager', 'partner'],
      };
      final changes = computeChildChanges(
        nodeId: 'manager',
        newParents: ['admin'],
        oldChildren: {'assoc'},
        newChildren: const {},
        graph: ParentGraph(parents),
      );
      expect(changes.single.parents, ['partner']);
    });

    test('nothing ticked or unticked means no changes', () {
      final parents = {
        'admin': <String>[],
        'assoc': ['admin'],
      };
      expect(
        computeChildChanges(
          nodeId: 'admin',
          newParents: const [],
          oldChildren: {'assoc'},
          newChildren: {'assoc'},
          graph: ParentGraph(parents),
        ),
        isEmpty,
      );
    });
  });
}
