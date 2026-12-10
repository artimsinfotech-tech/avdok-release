import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:avdok/all_pages_and_component_tree/Cases/Common/Functions/case_import.dart';
import 'package:avdok/services/xlsx_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

/// Header label without the required marker and format hint.
String _label(String header) => header.replaceAll(' *', '').split(' (').first;

/// A filled-in copy of the format: its header row, then one row per map of
/// column label → value.
Uint8List _filledFormat(List<Map<String, String>> rows) {
  final headers = decodeXlsx(
    buildCaseImportTemplate(),
    sheetName: 'Cases',
  ).rows.first.cells;
  final labels = headers.map(_label).toSet();
  for (final row in rows) {
    expect(labels, containsAll(row.keys), reason: 'unknown test column');
  }
  return encodeXlsx([
    XlsxSheet(
      name: 'Cases',
      rows: [
        [for (final header in headers) XlsxCell(header)],
        for (final row in rows)
          [for (final header in headers) XlsxCell(row[_label(header)] ?? '')],
      ],
    ),
  ]);
}

const _districtCase = {
  'Court': 'District Court',
  'State': 'west bengal',
  'District': 'Darjeeling',
  'Case Number': 'os 12/2024',
  'Case Filing Date': '15/01/2024',
  'CNR Number': 'wbdj 0100 1234 2024',
  'Court Proceeding': 'Applicant',
  'Applicant Name': 'Rahul  Sharma',
  'Applicant Contact Number': '+91 98765-43210',
  'Applicant Advocate Name': 'Adv. Priya Das',
  'Respondent Name': 'State of West Bengal',
};

/// Local calendar day [days] from today.
DateTime _inDays(int days) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day + days);
}

String _ddmmyyyy(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/'
    '${date.month.toString().padLeft(2, '0')}/${date.year}';

/// [_districtCase] with [hearing] columns filled in, parsed.
ParsedCaseImport _withHearing(Map<String, String> hearing) =>
    parseCaseImportFile(
      _filledFormat([
        {..._districtCase, ...hearing},
      ]),
    );

/// Errors for [_districtCase] with [hearing] columns filled in.
List<String> _hearingErrors(Map<String, String> hearing) =>
    _withHearing(hearing).errors.single.messages;

/// The hearings [_districtCase] is imported with when [hearing] columns are
/// filled in (the row must be valid).
List<CaseImportHearing> _importedHearings(Map<String, String> hearing) {
  final parsed = _withHearing(hearing);
  expect(parsed.errors, isEmpty, reason: '$hearing');
  return parsed.rows.single.hearings;
}

void main() {
  group('buildCaseImportTemplate', () {
    final bytes = buildCaseImportTemplate();

    test('opens on the Cases sheet with required columns marked', () {
      final table = decodeXlsx(bytes);
      expect(table.sheetName, 'Cases');
      expect(
        table.rows.single.cells,
        containsAll([
          'Court *',
          'Court Proceeding *',
          'Case Filing Date (DD/MM/YYYY)',
          'Applicant Advocate Name',
          'Respondent Name',
          'Verdict',
        ]),
      );
      // The hearing columns come last.
      expect(
        table.rows.single.cells.sublist(table.rows.single.cells.length - 5),
        [
          'Last Hearing Date (DD/MM/YYYY)',
          'Last Hearing Mode',
          'Last Hearing Summary',
          'Next Hearing Date (DD/MM/YYYY)',
          'Next Hearing Mode',
        ],
      );
    });

    test('has the instructions and the hidden state list', () {
      final instructions = decodeXlsx(bytes, sheetName: 'Instructions');
      expect(instructions.rows.first.cells.first, contains('How to fill'));
      final lists = decodeXlsx(bytes, sheetName: 'Lists');
      expect(lists.rows.map((r) => r.cells.first), contains('West Bengal'));
    });

    test('every part is well-formed XML with dropdowns on the sheet', () {
      final archive = ZipDecoder().decodeBytes(bytes);
      expect(archive.first.name, '[Content_Types].xml');
      for (final file in archive) {
        if (file.name.endsWith('.xml') || file.name.endsWith('.rels')) {
          XmlDocument.parse(utf8.decode(file.content));
        }
      }
      final sheet = utf8.decode(
        archive.findFile('xl/worksheets/sheet1.xml')!.content,
      );
      expect(sheet, contains('<formula1>Lists!\$A\$2:\$A\$37</formula1>'));
      expect(sheet, contains('&quot;Applicant,Respondent&quot;'));
      expect(sheet, contains('state="frozen"'));
    });
  });

  group('parseCaseImportFile', () {
    test('normalizes a valid row like the Add Case form', () {
      final parsed = parseCaseImportFile(_filledFormat([_districtCase]));
      expect(parsed.errors, isEmpty);
      final row = parsed.rows.single;
      expect(row.rowNumber, 2);
      expect(row['court'], 'District Court');
      expect(row['state'], 'West Bengal');
      expect(row['case_number'], 'OS 12/2024');
      expect(row['cnr_number'], 'WBDJ010012342024');
      expect(row['applicant_contact_number'], '9876543210');
      expect(row['case_status'], 'Ongoing');
      expect(row.filingDate, DateTime(2024, 1, 15));
      expect(row.representsApplicant, isTrue);
      expect(row.clientName, 'Rahul Sharma');
      expect(row.advocateName, 'Adv. Priya Das');
    });

    test('drops fields of other courts and maps common synonyms', () {
      final parsed = parseCaseImportFile(
        _filledFormat([
          {
            'Court': 'hc',
            'High Court': 'Calcutta High Court',
            'State': 'West Bengal',
            'Court Number': '4',
            'Case Number': 'WPA 1/2024',
            'Court Proceeding': 'Petitioner',
            'Case Status': 'Disposed',
            'Decision Date': '2024-03-05',
            'Verdict': 'won',
          },
        ]),
      );
      expect(parsed.errors, isEmpty);
      final row = parsed.rows.single;
      expect(row['court'], 'High Court');
      expect(row['state'], isNull);
      expect(row['court_number'], isNull);
      expect(row['court_proceeding'], 'Applicant');
      expect(row['case_status'], 'Closed');
      expect(row['verdict'], 'Won');
      expect(row.decisionDate, DateTime(2024, 3, 5));
    });

    test('reports every problem of a row, by Excel row number', () {
      final parsed = parseCaseImportFile(
        _filledFormat([
          _districtCase,
          {
            'Court': 'Magistrate',
            'Case Filing Date': '31/02/2024',
            'CNR Number': 'ABC',
            'Applicant Contact Number': '12345',
            'Applicant Name': 'Someone',
          },
          {
            'Court': 'Supreme Court',
            'Court Proceeding': 'Respondent',
            'Case Number': '9/2024',
            'Case Status': 'Closed',
          },
        ]),
      );
      expect(parsed.rows.map((r) => r.rowNumber), [2]);
      final row3 = parsed.errors.firstWhere((e) => e.rowNumber == 3).messages;
      expect(row3, [
        'Court "Magistrate" should be Supreme Court, High Court, Tribunal '
            'Court or District Court',
        'Case Filing Date "31/02/2024" isn\'t a date — use DD/MM/YYYY',
        'CNR Number "ABC" should be 16 letters and digits',
        'Court Proceeding is required: Applicant or Respondent',
        'Applicant Contact Number "12345" should be a 10-digit number',
      ]);
      final row4 = parsed.errors.firstWhere((e) => e.rowNumber == 4).messages;
      expect(row4, [
        'Decision Date is required for a closed case',
        'Verdict is required for a closed case',
      ]);
    });

    test('reads dates typed in several ways or stored as Excel dates', () {
      for (final value in [
        '15/01/2024',
        '15-1-24',
        '2024-01-15',
        '15 Jan 2024',
        '45306',
      ]) {
        final parsed = parseCaseImportFile(
          _filledFormat([
            {..._districtCase, 'Case Filing Date': value},
          ]),
        );
        expect(
          parsed.rows.single.filingDate,
          DateTime(2024, 1, 15),
          reason: value,
        );
      }
      final yearOnly = parseCaseImportFile(
        _filledFormat([
          {..._districtCase, 'Case Filing Date': '2024'},
        ]),
      );
      expect(yearOnly.rows, isEmpty);
    });

    test('rejects files that are not the format', () {
      expect(
        () => parseCaseImportFile(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<CaseImportException>()),
      );
      final otherSheet = encodeXlsx([
        const XlsxSheet(
          name: 'Sheet1',
          rows: [
            [XlsxCell('Name'), XlsxCell('Phone')],
          ],
        ),
      ]);
      expect(
        () => parseCaseImportFile(otherSheet),
        throwsA(
          isA<CaseImportException>().having(
            (e) => e.message,
            'message',
            contains('Court and Court Proceeding'),
          ),
        ),
      );
      expect(
        () => parseCaseImportFile(_filledFormat([])),
        throwsA(
          isA<CaseImportException>().having(
            (e) => e.message,
            'message',
            startsWith('No cases found'),
          ),
        ),
      );
    });

    test('reads a workbook as Excel saves it', () {
      final parsed = parseCaseImportFile(_excelSavedWorkbook());
      expect(parsed.errors, isEmpty);
      final row = parsed.rows.single;
      expect(row['court'], 'Supreme Court');
      expect(row.clientName, 'Rahul Sharma');
      expect(row['applicant_contact_number'], '9876543210');
      expect(row.filingDate, DateTime(2024, 1, 15));
    });

    test('reads the last and next hearings with their modes', () {
      final parsed = parseCaseImportFile(
        _filledFormat([
          {
            ..._districtCase,
            'Last Hearing Date': '10/09/2024',
            'Last Hearing Mode': 'online',
            'Last Hearing Summary': 'Arguments heard',
            'Next Hearing Date': _ddmmyyyy(_inDays(30)),
            'Next Hearing Mode': 'Physical',
          },
          _districtCase,
        ]),
      );
      expect(parsed.errors, isEmpty);
      final [last, next] = parsed.rows.first.hearings;
      expect(last.date, DateTime(2024, 9, 10));
      expect(last.mode, 'Virtual');
      expect(last.summary, 'Arguments heard');
      expect(last.upcoming, isFalse);
      expect(next.date, _inDays(30));
      expect(next.mode, 'Onsite');
      expect(next.summary, isEmpty);
      expect(next.upcoming, isTrue);
      expect(parsed.rows.last.hearings, isEmpty);
    });

    test('holds the last hearing to the dates the form allows', () {
      // The mode is optional, and a mode or summary without a date is left
      // out: the case is still imported (the template's instructions).
      expect(
        _importedHearings({
          'Last Hearing Mode': 'Onsite',
          'Last Hearing Summary': 'Arguments heard',
        }),
        isEmpty,
      );
      final dateOnly = _importedHearings({'Last Hearing Date': '10/09/2024'});
      expect(dateOnly.single.date, DateTime(2024, 9, 10));
      expect(dateOnly.single.mode, isNull);
      expect(dateOnly.single.upcoming, isFalse);
      // A mode that isn't Virtual or Onsite is still an error.
      expect(
        _hearingErrors({
          'Last Hearing Date': '10/09/2024',
          'Last Hearing Mode': 'Phone',
        }),
        ['Last Hearing Mode "Phone" should be Virtual or Onsite'],
      );
      expect(
        _hearingErrors({
          'Last Hearing Date': _ddmmyyyy(_inDays(1)),
          'Last Hearing Mode': 'Onsite',
        }),
        ["Last Hearing Date can't be in the future"],
      );
      expect(
        _hearingErrors({
          'Last Hearing Date': '01/01/2024',
          'Last Hearing Mode': 'Onsite',
        }),
        ["Last Hearing Date can't be before the Case Filing Date"],
      );
      expect(
        _hearingErrors({
          'Case Status': 'Closed',
          'Decision Date': '01/03/2024',
          'Verdict': 'Won',
          'Last Hearing Date': '10/09/2024',
          'Last Hearing Mode': 'Onsite',
        }),
        ["Last Hearing Date can't be after the Decision Date"],
      );
    });

    test('keeps the next hearing upcoming and on an ongoing case', () {
      // As for the last hearing: mode optional, nothing without a date.
      expect(_importedHearings({'Next Hearing Mode': 'Virtual'}), isEmpty);
      final next = _importedHearings({
        'Next Hearing Date': _ddmmyyyy(_inDays(7)),
      });
      expect(next.single.date, _inDays(7));
      expect(next.single.mode, isNull);
      expect(next.single.upcoming, isTrue);
      expect(
        _hearingErrors({
          'Next Hearing Date': _ddmmyyyy(_inDays(-1)),
          'Next Hearing Mode': 'Virtual',
        }),
        ['Next Hearing Date is in the past — put it in Last Hearing Date'],
      );
      expect(
        _hearingErrors({
          'Last Hearing Date': _ddmmyyyy(_inDays(0)),
          'Last Hearing Mode': 'Onsite',
          'Next Hearing Date': _ddmmyyyy(_inDays(0)),
          'Next Hearing Mode': 'Onsite',
        }),
        ['Next Hearing Date must be after the Last Hearing Date'],
      );
      expect(
        _hearingErrors({
          'Case Status': 'Closed',
          'Decision Date': '01/03/2024',
          'Verdict': 'Lost',
          'Next Hearing Date': _ddmmyyyy(_inDays(7)),
          'Next Hearing Mode': 'Onsite',
        }),
        ["A closed case can't have a Next Hearing Date"],
      );
    });
  });

  group('caseImportNameKey', () {
    void same(String a, String b, {bool advocate = false}) => expect(
      caseImportNameKey(a, advocate: advocate),
      caseImportNameKey(b, advocate: advocate),
      reason: '"$a" vs "$b"',
    );

    test('ignores case, spacing, punctuation, titles and word order', () {
      same('Adv. Priya  Das', 'priya das', advocate: true);
      same('DAS, Priya', 'Priya Das', advocate: true);
      same('Mr. Rahul Sharma', 'rahul sharma');
      same('M/s HDFC Bank Ltd.', 'HDFC BANK LIMITED');
      same('राम कुमार', 'कुमार राम');
    });

    test('keeps different people apart', () {
      expect(
        caseImportNameKey('Rahul Sharma'),
        isNot(caseImportNameKey('Rahul Kumar Sharma')),
      );
      expect(
        caseImportNameKey('राम कुमार'),
        isNot(caseImportNameKey('श्याम कुमार')),
      );
      // "Adv." is only a title for advocates, never part of a client match.
      expect(caseImportNameKey('Adv. Priya Das', advocate: true), 'das priya');
    });
  });

  group('eCourts export', () {
    final records = decodeECourtsExport(_eCourtsExport);
    final today = DateTime(2026, 10, 27);
    final arcilIsClient = {
      caseImportNameKey('Asset Reconstruction Company (India) Limited (Arcil)'),
    };

    test('decodes an array of JSON-encoded cases', () {
      expect(records, hasLength(2));
      expect(records.first['cino'], 'WBDJ0E0025902026');
      expect(
        () => decodeECourtsExport('not json'),
        throwsA(isA<CaseImportException>()),
      );
      expect(
        () => decodeECourtsExport('[]'),
        throwsA(isA<CaseImportException>()),
      );
    });

    test('maps a decided District Court case', () {
      final parsed = eCourtsCasesToRows(
        records,
        defaultSide: 'Applicant',
        clientNameKeys: arcilIsClient,
        today: today,
      );
      expect(parsed.errors, isEmpty);
      final row = parsed.rows.first;
      expect(row.values, {
        'court': 'District Court',
        'state': 'West Bengal',
        'district': 'Darjeeling',
        'court_complex': 'Additional Chief Judicial Magistrate',
        'court_number': 'ACJM',
        'case_type': 'Misc Case-Crl.',
        'case_number': '130/2026',
        'cnr_number': 'WBDJ0E0025902026',
        'applicant_name':
            'Asset Reconstruction Company (India) Limited (ARCIL)',
        'respondent_name': 'Smt. Disha Debnath',
        'court_proceeding': 'Applicant',
        'client_type': 'Organization',
        'case_status': 'Closed',
        'verdict': 'Won',
      });
      expect(row.decisionDate, DateTime(2026, 7, 28));
      expect(
        row.clientName,
        'Asset Reconstruction Company (India) Limited (ARCIL)',
      );
      final hearing = row.hearings.single;
      expect(hearing.date, DateTime(2026, 7, 28));
      expect(hearing.summary, 'Purpose: Hearing');
      expect(hearing.upcoming, isFalse);
    });

    test('maps a pending case and its last listing', () {
      final row = eCourtsCasesToRows(
        records,
        defaultSide: 'Applicant',
        clientNameKeys: arcilIsClient,
        today: today,
      ).rows.last;
      expect(row['case_number'], '328/2026');
      expect(row['court_number'], 'JM III');
      expect(row['case_status'], 'Ongoing');
      expect(row['verdict'], isNull);
      expect(row.decisionDate, isNull);
      // Neither party is a client yet, so the chosen side applies.
      expect(row['court_proceeding'], 'Applicant');
      expect(row.clientName, 'ICICI Bank Ltd.');
      expect(row['client_type'], 'Organization');
      final hearing = row.hearings.single;
      expect(hearing.date, DateTime(2026, 9, 9));
      expect(hearing.summary, 'Purpose: Appearance of both sides');
    });

    test('takes the side from the client, else the chosen default', () {
      final asRespondent = eCourtsCasesToRows(
        records,
        defaultSide: 'Respondent',
        today: today,
      ).rows.first;
      expect(asRespondent['court_proceeding'], 'Respondent');
      expect(asRespondent.clientName, 'Smt. Disha Debnath');
      expect(asRespondent['client_type'], isNull);
      // ALLOWED went the petitioner's way, so the respondent lost.
      expect(asRespondent['verdict'], 'Lost');

      final withClient = eCourtsCasesToRows(
        records,
        defaultSide: 'Respondent',
        clientNameKeys: arcilIsClient,
        today: today,
      ).rows.first;
      expect(withClient['court_proceeding'], 'Applicant');
    });

    test(
      'schedules future listings and keeps closed cases to their decision',
      () {
        final record = {
          ...records.last,
          'date_last_list': '2026-09-09',
          'date_next_list': '2026-11-20',
        };
        final pending = eCourtsCasesToRows(
          [record],
          defaultSide: 'Applicant',
          today: today,
        ).rows.single;
        expect(pending.hearings.map((h) => (h.date, h.upcoming)), [
          (DateTime(2026, 9, 9), false),
          (DateTime(2026, 11, 20), true),
        ]);

        final decided = eCourtsCasesToRows(
          [
            {
              ...record,
              'date_of_decision': '2026-10-01',
              'disp_name': 'Dismissed',
            },
          ],
          defaultSide: 'Applicant',
          today: today,
        ).rows.single;
        expect(decided['verdict'], 'Lost');
        expect(decided.hearings.map((h) => h.date), [DateTime(2026, 9, 9)]);
      },
    );

    test('reads High Court cases and reports unreadable entries', () {
      final parsed = eCourtsCasesToRows(
        [
          {
            ...records.first,
            'ltype_name': 'HC',
            'establishment_name': 'High Court of Calcutta',
          },
          const {},
        ],
        defaultSide: 'Applicant',
        today: today,
      );
      final row = parsed.rows.single;
      expect(row['court'], 'High Court');
      expect(row['high_court'], 'High Court of Calcutta');
      expect(row['state'], isNull);
      expect(row['court_number'], isNull);
      expect(parsed.errors.single.rowNumber, 2);
    });
  });
}

/// The myCases.txt the eCourts Services app exported for two cases.
const _eCourtsExport =
    r'''["{\"cino\":\"WBDJ0E0025902026\",\"type_name\":\"Misc Case-Crl.\",\"fil_type_name\":\"Misc Case-Crl.\",\"case_no\":\"205600001302026\",\"reg_year\":2026,\"reg_no\":130,\"petparty_name\":\"Asset Reconstruction Company (India) Limited (ARCIL)\",\"resparty_name\":\"Smt. Disha Debnath\",\"fil_year\":2026,\"fil_no\":2590,\"establishment_name\":\"Additional Chief Judicial Magistrate\",\"establishment_code\":8,\"state_code\":16,\"district_code\":17,\"state_name\":\"West Bengal\",\"district_name\":\"Darjeeling\",\"date_next_list\":\"2026-07-28\",\"date_of_decision\":\"2026-07-28\",\"date_last_list\":\"2026-07-28\",\"updated\":true,\"court_no_desg_name\":\"ACJM\",\"ltype_name\":\"DC\",\"lpetparty_name\":\"\",\"lresparty_name\":\"\",\"lstate_name\":\"\",\"ldistrict_name\":\"\",\"lcourt_no_desg_name\":\"Case is not allocated to court.\",\"note\":\"\",\"disp_name\":\"ALLOWED\",\"ldisp_name\":null,\"purpose_name\":\"Hearing \",\"lpurpose_name\":null}","{\"cino\":\"WBDJ0E0011192026\",\"type_name\":\"C R Case\",\"fil_type_name\":\"C R Case\",\"case_no\":\"205500003282026\",\"reg_year\":2026,\"reg_no\":328,\"petparty_name\":\"ICICI Bank Ltd.\",\"resparty_name\":\"Brijesh Patel H\",\"fil_year\":2026,\"fil_no\":1119,\"establishment_name\":\"Additional Chief Judicial Magistrate\",\"establishment_code\":8,\"state_code\":16,\"district_code\":17,\"state_name\":\"West Bengal\",\"district_name\":\"Darjeeling\",\"date_next_list\":\"2026-09-09\",\"date_of_decision\":null,\"date_last_list\":\"2026-09-09\",\"updated\":true,\"court_no_desg_name\":\"JM III\",\"ltype_name\":\"DC\",\"lpetparty_name\":\"\",\"lresparty_name\":\"\",\"lstate_name\":\"\",\"ldistrict_name\":\"\",\"lcourt_no_desg_name\":\"Case is not allocated to court.\",\"note\":\"\",\"purpose_name\":\"Appearance of both sides \",\"lpurpose_name\":null}"]''';

/// A small workbook shaped the way Excel writes one: shared strings (one with
/// rich text and a phonetic run), numbers in exponent form, a date serial,
/// a prefixed namespace, an absolute relationship target and a sheet that
/// isn't called "Cases".
Uint8List _excelSavedWorkbook() {
  const main = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  const rel =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  final strings = [
    'Court *',
    'Court Proceeding *',
    'Applicant Name',
    'Case Filing Date (DD/MM/YYYY)',
    'Applicant Contact Number',
    'Supreme Court',
    'Applicant',
  ];
  final archive = Archive()
    ..addFile(
      ArchiveFile.string(
        '_rels/.rels',
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="$rel/officeDocument" Target="xl/workbook.xml"/>'
            '</Relationships>',
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'xl/workbook.xml',
        '<workbook xmlns="$main" xmlns:r="$rel"><sheets>'
            '<sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>',
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'xl/_rels/workbook.xml.rels',
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="$rel/worksheet" Target="/xl/worksheets/sheet1.xml"/>'
            '<Relationship Id="rId2" Type="$rel/sharedStrings" Target="sharedStrings.xml"/>'
            '</Relationships>',
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'xl/sharedStrings.xml',
        '<sst xmlns="$main">'
            '${strings.map((s) => '<si><t>$s</t></si>').join()}'
            '<si><r><t xml:space="preserve">Rahul </t></r><r><rPr><b/></rPr>'
            '<t>Sharma</t></r><rPh sb="0" eb="1"><t>ラ</t></rPh></si>'
            '</sst>',
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'xl/worksheets/sheet1.xml',
        '<x:worksheet xmlns:x="$main"><x:sheetData>'
            '<x:row r="1">'
            '${[for (var i = 0; i < 5; i++) '<x:c r="${String.fromCharCode(65 + i)}1" t="s"><x:v>$i</x:v></x:c>'].join()}'
            '</x:row>'
            '<x:row r="2">'
            '<x:c r="A2" t="s"><x:v>5</x:v></x:c>'
            '<x:c r="B2" t="s"><x:v>6</x:v></x:c>'
            '<x:c r="C2" t="s"><x:v>7</x:v></x:c>'
            '<x:c r="D2" s="1"><x:v>45306</x:v></x:c>'
            '<x:c r="E2"><x:v>9.87654321E9</x:v></x:c>'
            '</x:row>'
            '</x:sheetData></x:worksheet>',
      ),
    );
  return ZipEncoder().encodeBytes(archive);
}
