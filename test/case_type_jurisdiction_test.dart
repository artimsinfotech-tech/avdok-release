import 'package:avdok/all_pages_and_component_tree/Cases/Common/add_new_case.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('caseTypeMatchesJurisdiction', () {
    const parents =
        '{"court":["97a08256-fe00-5581-9bef-4f9d139e8b64"],"court_complex":["complex-a"]}';

    test('Supreme Court matches only its specific court parent ID', () {
      expect(
        caseTypeMatchesJurisdiction(
          parents,
          court: 'Supreme Court',
          courtComplexId: null,
        ),
        isTrue,
      );
      expect(
        caseTypeMatchesJurisdiction(
          '{"court":["another-court-id"]}',
          court: 'Supreme Court',
          courtComplexId: null,
        ),
        isFalse,
      );
      expect(
        caseTypeMatchesJurisdiction(
          '{"court":[]}',
          court: 'Supreme Court',
          courtComplexId: null,
        ),
        isFalse,
      );
    });

    test('other courts match only the selected court complex', () {
      expect(
        caseTypeMatchesJurisdiction(
          parents,
          court: 'District Court',
          courtComplexId: 'complex-a',
        ),
        isTrue,
      );
      expect(
        caseTypeMatchesJurisdiction(
          parents,
          court: 'High Court',
          courtComplexId: 'complex-b',
        ),
        isFalse,
      );
      expect(
        caseTypeMatchesJurisdiction(
          parents,
          court: 'District Court',
          courtComplexId: null,
        ),
        isFalse,
      );
    });

    test(
      'High Court matches zone_bench for selected bench ID or high court benches',
      () {
        const highCourtParents =
            '{"zone_bench":["bench-allahabad-1","bench-lucknow-2"]}';

        expect(
          caseTypeMatchesJurisdiction(
            highCourtParents,
            court: 'High Court',
            courtComplexId: null,
            benchId: 'bench-allahabad-1',
          ),
          isTrue,
        );
        expect(
          caseTypeMatchesJurisdiction(
            highCourtParents,
            court: 'High Court',
            courtComplexId: null,
            benchId: 'bench-other',
          ),
          isFalse,
        );
        expect(
          caseTypeMatchesJurisdiction(
            highCourtParents,
            court: 'High Court',
            courtComplexId: null,
            highCourtId: 'hc-1',
            highCourtBenchIds: ['bench-lucknow-2'],
          ),
          isTrue,
        );
        expect(
          caseTypeMatchesJurisdiction(
            highCourtParents,
            court: 'High Court',
            courtComplexId: null,
            highCourtId: 'hc-1',
            highCourtBenchIds: ['bench-other'],
          ),
          isFalse,
        );
      },
    );

    test(
      'Tribunal Court matches parents["tribunal"] or parents["zone_bench"]',
      () {
        const tribunalParents = '{"tribunal":["tribunal-tdsat-1"]}';
        const benchParents =
            '{"zone_bench":["bench-nclt-ahmedabad","sub-bench-dcdrc-1"]}';

        // 1. Direct tribunal ID match (e.g. TDSAT, ATFP)
        expect(
          caseTypeMatchesJurisdiction(
            tribunalParents,
            court: 'Tribunal Court',
            courtComplexId: null,
            tribunalId: 'tribunal-tdsat-1',
          ),
          isTrue,
        );
        expect(
          caseTypeMatchesJurisdiction(
            tribunalParents,
            court: 'Tribunal Court',
            courtComplexId: null,
            tribunalId: 'tribunal-other',
          ),
          isFalse,
        );

        // 2. Bench ID match (e.g. NCLT, NCLAT, ITAT)
        expect(
          caseTypeMatchesJurisdiction(
            benchParents,
            court: 'Tribunal Court',
            courtComplexId: null,
            tribunalId: 'tribunal-nclt',
            tribunalBenchId: 'bench-nclt-ahmedabad',
          ),
          isTrue,
        );
        expect(
          caseTypeMatchesJurisdiction(
            benchParents,
            court: 'Tribunal Court',
            courtComplexId: null,
            tribunalId: 'tribunal-nclt',
            tribunalBenchId: 'bench-other',
          ),
          isFalse,
        );

        // 3. Sub-bench ID match (e.g. District Commission under State)
        expect(
          caseTypeMatchesJurisdiction(
            benchParents,
            court: 'Tribunal Court',
            courtComplexId: null,
            tribunalId: 'tribunal-dcdrc',
            tribunalBenchId: 'state-ap',
            tribunalSubBenchId: 'sub-bench-dcdrc-1',
          ),
          isTrue,
        );
        expect(
          caseTypeMatchesJurisdiction(
            benchParents,
            court: 'Tribunal Court',
            courtComplexId: null,
            tribunalId: 'tribunal-dcdrc',
            tribunalBenchId: 'state-ap',
            tribunalSubBenchId: 'sub-bench-other',
          ),
          isFalse,
        );

        // 4. Missing tribunal ID returns false
        expect(
          caseTypeMatchesJurisdiction(
            tribunalParents,
            court: 'Tribunal Court',
            courtComplexId: null,
            tribunalId: null,
          ),
          isFalse,
        );
      },
    );

    test('Tribunal filtering uses only the deepest selected parent ID', () {
      for (final kind in ['state', 'state_commission', 'zone_bench']) {
        expect(
          caseTypeMatchesJurisdiction(
            '{"$kind":["selected-parent"]}',
            court: 'Tribunal Court',
            courtComplexId: null,
            tribunalId: 'tribunal',
            tribunalBenchId: 'selected-parent',
          ),
          isTrue,
        );
      }
      expect(
        caseTypeMatchesJurisdiction(
          '{"tribunal":["tribunal"],"zone_bench":["state"]}',
          court: 'Tribunal Court',
          courtComplexId: null,
          tribunalId: 'tribunal',
          tribunalBenchId: 'state',
          tribunalSubBenchId: 'district',
        ),
        isFalse,
      );
    });

    test('missing or malformed parents do not match', () {
      expect(
        caseTypeMatchesJurisdiction(
          null,
          court: 'Supreme Court',
          courtComplexId: null,
        ),
        isFalse,
      );
      expect(
        caseTypeMatchesJurisdiction(
          'not json',
          court: 'Supreme Court',
          courtComplexId: null,
        ),
        isFalse,
      );
      expect(
        caseTypeMatchesJurisdiction(
          parents,
          court: null,
          courtComplexId: 'complex-a',
        ),
        isFalse,
      );
    });
  });
}
