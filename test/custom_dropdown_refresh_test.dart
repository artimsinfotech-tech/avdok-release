import 'package:avdok/Global/widgets/custom_dropdown.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final hasDesignations in [true, false]) {
    testWidgets(
      'Add Designation action opens directly with ${hasDesignations ? 'existing' : 'no'} options',
      (tester) async {
        var addPressed = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CustomDropdown<String>(
                value: null,
                hintText: 'Select Designation',
                showAddButton: true,
                addButtonText: 'Add Designation',
                addButtonIcon: Icons.add_circle_outline_rounded,
                requireConfirmation: false,
                onAddPressed: () => addPressed = true,
                items: hasDesignations
                    ? const [
                        DropdownMenuItem(
                          value: 'associate',
                          child: Text('Associate'),
                        ),
                      ]
                    : const [],
                onChanged: (_) {},
              ),
            ),
          ),
        );

        await tester.tap(find.text('Select Designation'));
        await tester.pumpAndSettle();
        expect(find.text('Add Designation'), findsOneWidget);
        if (hasDesignations) {
          expect(
            tester.getTopLeft(find.text('Add Designation')).dy,
            lessThan(tester.getTopLeft(find.text('Associate')).dy),
          );
        }

        await tester.tap(find.text('Add Designation'));
        await tester.pumpAndSettle();

        expect(addPressed, isTrue);
        expect(find.text('Add Designation'), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
      },
    );
  }

  testWidgets('open dropdown remains open when case types arrive', (
    tester,
  ) async {
    final entries = ValueNotifier<List<DropdownMenuEntry<String>>>([
      const DropdownMenuEntry(value: 'initial', label: 'Initial type'),
    ]);
    addTearDown(entries.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<List<DropdownMenuEntry<String>>>(
            valueListenable: entries,
            builder: (context, options, _) => CustomDropdown<String>(
              value: null,
              hintText: 'Select Case Type',
              menuEntries: options,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Select Case Type'));
    await tester.pumpAndSettle();
    expect(find.text('Initial type'), findsOneWidget);

    entries.value = [
      const DropdownMenuEntry(value: 'updated', label: 'Updated type'),
    ];
    await tester.pumpAndSettle();

    expect(find.text('Updated type'), findsOneWidget);
    expect(find.text('Initial type'), findsNothing);
  });

  testWidgets('while dropdown is loading it does not open on tap', (
    tester,
  ) async {
    final isLoading = ValueNotifier<bool>(true);
    addTearDown(isLoading.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: isLoading,
            builder: (context, loading, _) => CustomDropdown<String>(
              value: null,
              isLoading: loading,
              hintText: loading ? 'Loading case types…' : 'Select Case Type',
              items: const [
                DropdownMenuItem(value: '1', child: Text('Type 1')),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    // Tap while loading -> should not open (use pump() since CircularProgressIndicator animates continuously)
    await tester.tap(find.text('Loading case types…'));
    await tester.pump();
    expect(find.text('Type 1'), findsNothing);

    // Stop loading -> now tap opens
    isLoading.value = false;
    await tester.pumpAndSettle();

    await tester.tap(find.text('Select Case Type'));
    await tester.pumpAndSettle();
    expect(find.text('Type 1'), findsOneWidget);
  });
}
