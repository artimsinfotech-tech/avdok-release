import 'package:avdok/all_pages_and_component_tree/Reports/Common/report_live.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/services/globals.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

FirmModel _firm({String id = 'f1', String? gst, String name = 'Firm'}) =>
    FirmModel(
      id: id,
      createdAt: DateTime(2026),
      firmName: name,
      ownerId: 'o',
      gstNumber: gst,
    );

class _Probe extends StatefulWidget {
  final List<String> log;

  const _Probe(this.log);

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with LiveFirmReport<_Probe> {
  int builds = 0;

  @override
  void initState() {
    super.initState();
    attachLiveFirm();
  }

  @override
  void dispose() {
    detachLiveFirm();
    super.dispose();
  }

  @override
  void restartStreams() => widget.log.add('restart');

  @override
  void onFirmDetailsChanged() => widget.log.add('details');

  @override
  Widget build(BuildContext context) {
    builds++;
    return Text(
      'GST: ${Globals.firmDetails?.gstNumber ?? '-'}',
      textDirection: TextDirection.ltr,
    );
  }
}

void main() {
  setUp(() => Globals.firmDetails = null);
  tearDown(() => Globals.firmDetails = null);

  testWidgets(
    'a firm that loads after the report opened restarts its streams',
    (tester) async {
      final log = <String>[];
      await tester.pumpWidget(_Probe(log)); // opened with no firm yet
      expect(find.text('GST: -'), findsOneWidget);

      Globals.firmDetails = _firm();
      await tester.pump();
      expect(log, ['restart', 'details']);
    },
  );

  testWidgets('switching firm restarts the streams again', (tester) async {
    Globals.firmDetails = _firm(id: 'f1');
    final log = <String>[];
    await tester.pumpWidget(_Probe(log));

    Globals.firmDetails = _firm(id: 'f2');
    await tester.pump();
    expect(log, ['restart', 'details']);
  });

  testWidgets(
    'editing the firm (GST number) rebuilds without restarting streams',
    (tester) async {
      Globals.firmDetails = _firm();
      final log = <String>[];
      await tester.pumpWidget(_Probe(log));
      expect(find.text('GST: -'), findsOneWidget);

      Globals.firmDetails = _firm(gst: '19AAUCA4952G1Z6');
      await tester.pump();

      // same firm id → streams are kept; the GST number shows immediately
      expect(log, ['details']);
      expect(find.text('GST: 19AAUCA4952G1Z6'), findsOneWidget);
    },
  );

  testWidgets('the listener is removed when the report closes', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(_Probe(log));
    await tester.pumpWidget(const SizedBox());

    Globals.firmDetails = _firm(id: 'late');
    await tester.pump();
    expect(log, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
