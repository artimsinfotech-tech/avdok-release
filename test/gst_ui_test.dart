import 'dart:convert';

import 'package:avdok/all_pages_and_component_tree/Reports/Common/gst_report_heads.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Common/gst_reports.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/gst_core.dart';
import 'package:avdok/all_pages_and_component_tree/Reports/Function/profit_loss_data.dart'
    show fyStartOf;
import 'package:avdok/Global/widgets/custom_dropdown.dart';
import 'package:avdok/database/database.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/services/globals.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _gstin = '19AAUCA4952G1Z6';

// Fixtures follow the filing month selected by default within the current FY.
final _now = DateTime.now();
final _defaultMonthIndex = (_now.month + 7) % 12;
final _defaultMonth = GstPeriod.month(fyStartOf(_now), _defaultMonthIndex);
DateTime _d(int day) =>
    DateTime(_defaultMonth.from.year, _defaultMonth.from.month, day);

Client _client(String id, String name, String state, {String? gstin}) => Client(
  id: id,
  createdAt: DateTime(2026, 1, 1),
  name: name,
  state: state,
  org: gstin != null,
  gstNumber: gstin,
  rowDeleted: false,
);

Invoice _inv(
  String no,
  int day,
  String client,
  double total, {
  int gst = 0,
  bool deleted = false,
}) => Invoice(
  id: 'id-$no',
  createdAt: _d(day),
  rowDeleted: deleted,
  invoiceNumber: no,
  invoiceDate: _d(day),
  clientId: client,
  items: jsonEncode([
    {
      'name': 'Legal service',
      'rate': total,
      'qty': 1,
      'total': total,
      'gst': gst,
      'gst_amount': total * gst / 100,
      'hsn': '998212',
    },
  ]),
);

({
  String gstin,
  String? state,
  String name,
  List<Invoice> invoices,
  List<Client> clients,
})
_data({String gstin = _gstin, bool empty = false}) => (
  gstin: gstin,
  state: 'West Bengal',
  name: 'Test Law Firm',
  invoices: empty
      ? const <Invoice>[]
      : [
          _inv('INV-26-27-001', 3, 'c1', 50000), // reverse charge
          _inv('INV-26-27-002', 5, 'c2', 10000, gst: 18), // B2B, IGST
          _inv('INV-26-27-003', 8, 'c3', 20000), // exempt
          _inv('INV-26-27-004', 10, 'c3', 8775.45, gst: 5), // B2CS
          _inv('INV-26-27-005', 12, 'c4', 150000, gst: 18), // B2CL
          _inv('INV-26-27-007', 20, 'c3', 3000), // gap at 006
        ],
  clients: [
    _client('c1', 'Alpha Pvt Ltd', 'West Bengal', gstin: '19ABCDE1234F1Z5'),
    _client('c2', 'Beta Ltd', 'Karnataka', gstin: '29ABCDE1234F1Z5'),
    _client('c3', 'Ravi Individual', 'West Bengal'),
    _client('c4', 'Meena Individual', 'Maharashtra'),
  ],
);

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo)),
  // The test font is much wider than the app's real font; scale text down so
  // only genuine layout problems are reported.
  builder: (context, c) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: const TextScaler.linear(0.6)),
    child: c!,
  ),
  home: Scaffold(body: child),
);

Future<void> _size(WidgetTester t, double w, [double h = 1000]) async {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

FirmModel _firm({String? gst}) => FirmModel(
  id: 'f',
  createdAt: DateTime(2026),
  firmName: 'Firm',
  ownerId: 'o',
  gstNumber: gst,
);

void main() {
  tearDown(() => Globals.firmDetails = null);

  group('GST card visibility', () {
    test('only firms with a GST number get GST reports', () {
      Globals.firmDetails = null;
      expect(firmHasGst(), isFalse);
      Globals.firmDetails = _firm();
      expect(firmHasGst(), isFalse);
      Globals.firmDetails = _firm(gst: '   ');
      expect(firmHasGst(), isFalse);
      Globals.firmDetails = _firm(gst: _gstin);
      expect(firmHasGst(), isTrue);
    });

    test('the sub-cards follow the GST report list', () {
      expect(kGstSections.map((s) => s.title), [
        'GSTR-1',
        'GSTR-3B',
        'GSTR-9 (Annual)',
        'Internal Audit',
        'GST Tax Register',
      ]);
      expect(kGstSections.where((s) => s.misc).map((s) => s.id), [
        'gst_audit',
        'gst_register',
      ]);
      expect(gstSectionById('gstr3b')!.title, 'GSTR-3B');
      expect(gstSectionById('profit_loss'), isNull);
      for (final id in ['gstr2', 'gstr2a_recon', 'gstr2b_recon']) {
        expect(gstSectionById(id), isNull);
      }
      expect(gstSectionById('gstr3b')!.subtitle, contains('CA working paper'));
      expect(gstSectionById('gstr9')!.subtitle, contains('CA working paper'));
    });

    for (final width in [280.0, 340.0, 500.0]) {
      testWidgets(
        'GST container shows all reports and selects at width $width',
        (tester) async {
          await _size(tester, width);
          var selectedId = 'general_ledger';
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) => ListView(
                    children: [
                      GstGroupTile(
                        sections: kGstSections,
                        selectedId: selectedId,
                        onSelected: (id) => setState(() => selectedId = id),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          expect(find.text('GST Reports'), findsOneWidget);
          expect(find.byType(GstSubTile), findsNWidgets(5));
          expect(find.text('GSTR-2'), findsNothing);
          expect(find.text('GSTR-2A Reconciliation'), findsNothing);
          expect(find.text('GSTR-2B Reconciliation'), findsNothing);
          for (final section in kGstSections) {
            expect(find.text(section.title), findsOneWidget);
          }
          expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
          await tester.tap(find.text('GSTR-1'));
          await tester.pump();
          expect(selectedId, 'gstr1');
          expect(
            tester.widget<GstSubTile>(find.byType(GstSubTile).first).isSelected,
            isTrue,
          );
          await tester.ensureVisible(find.text('GST Tax Register'));
          await tester.tap(find.text('GST Tax Register'));
          await tester.pump();
          expect(selectedId, 'gst_register');
          expect(
            tester.widget<GstSubTile>(find.byType(GstSubTile).last).isSelected,
            isTrue,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('GST container displays a filtered list', (tester) async {
      String? opened;
      await tester.pumpWidget(
        _host(
          GstGroupTile(
            sections: [kGstSections.last],
            selectedId: 'general_ledger',
            onSelected: (id) => opened = id,
          ),
        ),
      );
      expect(find.text('GST Reports'), findsOneWidget);
      expect(find.text('GST Tax Register'), findsOneWidget);
      expect(find.text('GSTR-1'), findsNothing);
      await tester.tap(find.text('GST Tax Register'));
      expect(opened, 'gst_register');
      expect(tester.takeException(), isNull);
    });
  });

  group('GST panel', () {
    CustomDropdown<int> dropdown(WidgetTester tester, String title) =>
        tester.widget<CustomDropdown<int>>(
          find.byWidgetPredicate(
            (widget) => widget is CustomDropdown<int> && widget.title == title,
          ),
        );

    Future<void> pumpPanel(
      WidgetTester tester,
      String id, {
      double width = 1000,
      bool empty = false,
      String gstin = _gstin,
      ValueChanged<String>? onOpen,
    }) async {
      await _size(tester, width);
      await tester.pumpWidget(
        _host(
          GstReportsPanel(
            sectionId: id,
            onOpenSection: onOpen,
            testData: _data(empty: empty, gstin: gstin),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 800));
    }

    testWidgets('GSTR-1 shows the summary, sections and exports', (
      tester,
    ) async {
      await pumpPanel(tester, 'gstr1');
      expect(tester.takeException(), isNull);

      expect(find.textContaining('GSTR-1 ·'), findsOneWidget);
      expect(find.textContaining('Reverse charge supplies'), findsWidgets);
      expect(find.textContaining('B2B Invoices'), findsWidgets);
      expect(find.text('B2C Large Invoices (5A, 5B)'), findsOneWidget);
      expect(find.text('B2C Small (7)'), findsOneWidget);
      expect(find.text('Documents issued (13)'), findsOneWidget);
      expect(find.text('Taxable Sales'), findsNothing); // indented label
      expect(find.textContaining('Taxable Sales'), findsWidgets);

      // the three exports
      expect(find.byTooltip('Export PDF'), findsOneWidget);
      expect(
        find.byTooltip('Export Excel (GSTR-1 offline-tool format)'),
        findsOneWidget,
      );
      expect(
        find.byTooltip('Export JSON (GST offline-tool format)'),
        findsOneWidget,
      );
      // gap in the series is reported with a way to the audit
      expect(find.textContaining('found in this period'), findsOneWidget);
      expect(
        find.text('Review in Internal Audit'),
        findsNothing,
      ); // no callback
    });

    testWidgets('audit banner links to Internal Audit', (tester) async {
      String? opened;
      await pumpPanel(tester, 'gstr1', onOpen: (id) => opened = id);
      await tester.tap(find.text('Review in Internal Audit'));
      expect(opened, 'gst_audit');
    });

    testWidgets('Monthly / Quarterly toggle keeps the panel stable', (
      tester,
    ) async {
      await pumpPanel(tester, 'gstr1');
      final fy = fyStartOf(_now);
      final previousQuarter =
          ((DateTime(_now.year, _now.month - 3).month + 8) % 12) ~/ 3;
      expect(dropdown(tester, 'Financial Year').value, fy);
      expect(dropdown(tester, 'Month').value, _defaultMonthIndex);
      expect(find.text('GSTR-1 · ${_defaultMonth.label}'), findsOneWidget);

      await tester.tap(find.text('Quarterly'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(dropdown(tester, 'Quarter').value, previousQuarter);
      expect(dropdown(tester, 'Financial Year').value, fy);
      expect(
        find.text('GSTR-1 · ${GstPeriod.quarter(fy, previousQuarter).label}'),
        findsOneWidget,
      );

      await tester.tap(find.text('Monthly'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(dropdown(tester, 'Month').value, _defaultMonthIndex);
      expect(dropdown(tester, 'Financial Year').value, fy);
    });

    testWidgets('filing modes preserve their independently selected periods', (
      tester,
    ) async {
      await pumpPanel(tester, 'gstr1');
      final month = (_defaultMonthIndex + 5) % 12;
      dropdown(tester, 'Month').onChanged!(month);
      await tester.pump();

      await tester.tap(find.text('Quarterly'));
      await tester.pumpAndSettle();
      final quarter = (dropdown(tester, 'Quarter').value! + 1) % 4;
      dropdown(tester, 'Quarter').onChanged!(quarter);
      await tester.pump();

      await tester.tap(find.text('Monthly'));
      await tester.pumpAndSettle();
      expect(dropdown(tester, 'Month').value, month);
      await tester.tap(find.text('Quarterly'));
      await tester.pumpAndSettle();
      expect(dropdown(tester, 'Quarter').value, quarter);
      expect(dropdown(tester, 'Financial Year').value, fyStartOf(_now));
      expect(tester.takeException(), isNull);
    });

    for (final id in const [
      'gstr1',
      'gstr3b',
      'gstr9',
      'gst_register',
      'gst_audit',
    ]) {
      for (final width in const [1000.0, 620.0]) {
        testWidgets('$id renders at ${width.toInt()}px without overflow', (
          tester,
        ) async {
          await pumpPanel(tester, id, width: width);
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets(
      'GSTR-3B is an outward service working paper, not a payment calculation',
      (tester) async {
        await pumpPanel(tester, 'gstr3b');
        expect(
          find.textContaining('3.1 Outward service supplies'),
          findsOneWidget,
        );
        expect(
          find.text('Service sales only · CA working paper'),
          findsOneWidget,
        );
        expect(find.text('GST charged on services'), findsOneWidget);
        expect(find.textContaining('not assumed zero'), findsWidgets);
        expect(find.text('Tax payable'), findsNothing);
        expect(find.text('4. Eligible ITC'), findsNothing);
        expect(find.text('6.1 Payment of tax'), findsNothing);
        expect(find.byTooltip('Export PDF'), findsOneWidget);
        expect(find.byTooltip('Export Excel'), findsOneWidget);
      },
    );

    testWidgets('GSTR-9 has no period dropdown, only the year', (tester) async {
      await pumpPanel(tester, 'gstr9');
      expect(find.text('Financial Year', findRichText: true), findsWidgets);
      // no Filing toggle and no month / quarter picker — GSTR-9 is annual
      expect(find.text('Filing', findRichText: true), findsNothing);
      expect(find.text('Monthly'), findsNothing);
      expect(find.text('Quarterly'), findsNothing);
      expect(find.textContaining('Table 5'), findsOneWidget);
      expect(
        find.text('Annual service sales · CA working paper'),
        findsOneWidget,
      );
      expect(
        find.textContaining('not a complete GSTR-9 return'),
        findsOneWidget,
      );
      expect(find.text('Table 6-8 - Input tax credit'), findsNothing);
      expect(find.text('Paid through cash'), findsNothing);
      expect(find.text('Paid through ITC'), findsNothing);
      expect(find.byTooltip('Export PDF'), findsOneWidget);
      expect(find.byTooltip('Export Excel'), findsOneWidget);
    });

    testWidgets('Internal Audit lists the checks', (tester) async {
      await pumpPanel(tester, 'gst_audit');
      expect(find.text('Errors'), findsOneWidget);
      expect(find.text('Series gap'), findsOneWidget);
      expect(find.text('Reverse charge applied'), findsOneWidget);
    });

    testWidgets('Tax Register shows one row per invoice line', (tester) async {
      await pumpPanel(tester, 'gst_register');
      expect(find.text('INV-26-27-004'), findsOneWidget);
      expect(find.text('B2CS'), findsOneWidget);
      expect(find.text('B2B (RCM)'), findsOneWidget);
    });

    for (final id in ['gstr2', 'gstr2a_recon', 'gstr2b_recon']) {
      testWidgets(
        'retired purchase section $id falls back to service invoices',
        (tester) async {
          await pumpPanel(tester, id);
          expect(find.textContaining('GSTR-1 ·'), findsOneWidget);
          expect(find.textContaining('needs purchase data'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('an empty period shows empty tables, not an error', (
      tester,
    ) async {
      await pumpPanel(tester, 'gstr1', empty: true);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('found in this period'), findsNothing);
      expect(find.textContaining('No sales to GST-registered'), findsOneWidget);
    });

    testWidgets('an invalid firm GSTIN is reported', (tester) async {
      await pumpPanel(tester, 'gstr1', gstin: 'NOPE');
      expect(find.text('Firm GSTIN missing or invalid'), findsOneWidget);
    });
  });
}
