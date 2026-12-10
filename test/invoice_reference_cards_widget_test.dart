import 'package:avdok/all_pages_and_component_tree/Accounts/Invoice/Common/invoice_reference_details.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('cards editor adds and removes cards without overflow', (
    tester,
  ) async {
    final controllers = InvoiceReferenceControllers();
    var changes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 700,
              child: SingleChildScrollView(
                child: InvoiceReferenceCardsEditor(
                  controllers: controllers,
                  onChanged: () => changes++,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Reference 1'), findsOneWidget);
    expect(find.byTooltip('Remove this card'), findsNothing);
    // One field under the other: all four fields stack in a single column.
    final xs = {
      for (final f in InvoiceReferenceField.values)
        tester.getTopLeft(find.byType(TextField).at(f.index)).dx,
    };
    expect(xs.length, 1);

    // "Add New" only shows once the last card has data.
    expect(find.text('Add New'), findsNothing);
    controllers.cards.first[InvoiceReferenceField.fileNumber].text = 'FN';
    await tester.pump();
    expect(find.text('Add New'), findsOneWidget);

    await tester.tap(find.text('Add New'));
    await tester.pump();
    expect(find.text('Reference 2'), findsOneWidget);
    expect(controllers.cards.length, 2);
    // The new, empty card hides Add New again.
    expect(find.text('Add New'), findsNothing);

    await tester.tap(find.byTooltip('Remove this card').first);
    await tester.pump();
    expect(find.text('Reference 2'), findsNothing);
    expect(controllers.cards.length, 1);
    expect(changes, 2);
    expect(tester.takeException(), isNull);
  });
}
