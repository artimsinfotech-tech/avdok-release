import 'package:avdok/all_pages_and_component_tree/Reports/Phone/reports_phone.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo)),
  builder: (context, c) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: const TextScaler.linear(0.6)),
    child: c!,
  ),
  home: child,
);

void main() {
  testWidgets('ReportsPhone renders report cards and filters with search', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_host(const ReportsPhone()));
    await tester.pumpAndSettle();

    expect(find.text('Reports'), findsOneWidget);
    expect(find.text('General Ledger'), findsOneWidget);
    expect(find.text('Sales Analysis'), findsOneWidget);
    expect(find.text('Expense Report'), findsOneWidget);
    expect(find.text('Cash Flow Statement'), findsOneWidget);
    expect(find.text('Profit & Loss'), findsOneWidget);

    // Search for Expense
    await tester.enterText(find.byType(TextField), 'Expense');
    await tester.pumpAndSettle();

    expect(find.text('Expense Report'), findsOneWidget);
    expect(find.text('General Ledger'), findsNothing);
    expect(find.text('Sales Analysis'), findsNothing);

    // Clear search
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();

    expect(find.text('General Ledger'), findsOneWidget);
  });

  testWidgets('Tapping a report card opens the detail bottom sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_host(const ReportsPhone()));
    await tester.pumpAndSettle();

    // Tap on General Ledger card
    final glFinder = find.widgetWithText(ReportCard, 'General Ledger');
    expect(glFinder, findsOneWidget);
    await tester.tap(glFinder);
    await tester.pumpAndSettle();

    // Bottom sheet is shown
    expect(find.byType(ReportDetailBottomSheet), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);

    // Tap close button on bottom sheet
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    expect(find.byType(ReportDetailBottomSheet), findsNothing);
  });
}
