import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';

import '../../../Global/Constants/states.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../database/database.dart';
import '../../../services/supabase_ref_fetch_service.dart';
import 'case_edit_comp.dart';

/// Court-aware "Jurisdiction / Court Details" edit.
///
/// Mirrors the court-specific selectors of the add-case form, so each court
/// type can be updated with the same fields it was created with:
/// Supreme Court (judge), High Court (high court, bench), Tribunal Court
/// (tribunal, bench, sub-bench), Consumer Forum (forum level, state,
/// district forum) and District Court (state, district, court complex,
/// court number). Values are saved as names, the same as the add form, since
/// the `cases` table stores names.
class CaseJurisdictionEdit {
  static const _consumerTribunalPrefix = {
    'District': 'DCDRC',
    'State': 'SCDRC',
    'National': 'NCDRC',
  };

  static Future<void> show({
    required BuildContext context,
    required Case caseItem,
    required VoidCallback onSave,
    bool canCreateCourtComplex = false,
    VoidCallback? onAddCourtComplex,
  }) async {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final court = caseItem.court;

    final fields = <CaseEditFieldConfig>[];

    try {
      switch (court) {
        case 'High Court':
          fields.addAll(await _highCourtFields());
        case 'Tribunal Court':
          fields.addAll(await _tribunalFields());
        case 'Consumer Forum':
          fields.addAll(await _consumerForumFields(caseItem));
        case 'District Court':
          fields.addAll(
            _districtCourtFields(
              canCreateCourtComplex: canCreateCourtComplex,
              onAddCourtComplex: onAddCourtComplex,
            ),
          );
      }
    } catch (e) {
      debugPrint('CaseJurisdictionEdit: failed to load court data: $e');
      ToastService.show(
        'Could not load court details. Please check your connection and try again.',
        type: ToastType.error,
      );
      return;
    }

    if (court == 'District Court') {
      fields.add(
        const CaseEditFieldConfig(
          fieldName: 'court_number',
          label: 'Court Number',
          type: CaseEditFieldType.text,
          hintText: 'Enter court number',
          isUpperCaseAlphanumeric: true,
        ),
      );
    }
    fields.add(
      const CaseEditFieldConfig(
        fieldName: 'judge',
        label: 'Judge',
        type: CaseEditFieldType.text,
        hintText: 'Enter judge name',
      ),
    );

    if (!context.mounted) return;
    CaseEditDialog.show(
      context: context,
      caseItem: caseItem,
      colorScheme: colorScheme,
      textTheme: textTheme,
      fields: fields,
      initialValues: {
        'high_court': caseItem.highCourt,
        'bench': caseItem.bench,
        'tribunal': caseItem.tribunal,
        'sub_bench': caseItem.subBench,
        'tribunal_location': caseItem.tribunalLocation,
        'state': caseItem.state,
        'district': caseItem.district,
        'court_complex': caseItem.courtComplex,
        'court_number': caseItem.courtNumber,
        'judge': caseItem.judge,
      },
      dialogTitle: 'Jurisdiction / Court Details',
      headerIcon: Icons.account_balance_rounded,
      onSave: onSave,
    );
  }

  // ── helpers ────────────────────────────────────────────────────────────

  static String _s(Map<String, dynamic> row, String key) =>
      (row[key] ?? '').toString();

  static List<DropdownMenuItem<String>> _items(Iterable<String> names) {
    return [
      for (final name in names.where((n) => n.isNotEmpty).toSet())
        DropdownMenuItem<String>(value: name, child: Text(name)),
    ];
  }

  static String? _idOf(
    List<Map<String, dynamic>> rows,
    String nameKey,
    String? name,
  ) {
    if (name == null) return null;
    for (final row in rows) {
      if (_s(row, nameKey) == name) return _s(row, 'id');
    }
    return null;
  }

  static Iterable<String> _childNames(
    List<Map<String, dynamic>> benches, {
    required String parentType,
    required String? parentId,
  }) {
    if (parentId == null) return const [];
    return benches
        .where(
          (b) =>
              _s(b, 'parent_type') == parentType &&
              _s(b, 'parent_id') == parentId,
        )
        .map((b) => _s(b, 'bench_name'));
  }

  // ── High Court ─────────────────────────────────────────────────────────

  static Future<List<CaseEditFieldConfig>> _highCourtFields() async {
    final results = await Future.wait([
      SupabaseRefFetchService.fetchHighCourtLists(),
      SupabaseRefFetchService.fetchBenchLists(),
    ]);
    final highCourts = results[0];
    final benches = results[1];

    List<String> benchNames(Object? highCourtName) => _childNames(
      benches,
      parentType: 'high_court_list',
      parentId: _idOf(highCourts, 'high_court_name', highCourtName as String?),
    ).toList();

    return [
      CaseEditFieldConfig(
        fieldName: 'high_court',
        label: 'High Court',
        type: CaseEditFieldType.dropdown,
        hintText: 'Select High Court',
        showSearch: true,
        searchHintText: 'Search high court...',
        dropdownItems: _items(highCourts.map((r) => _s(r, 'high_court_name'))),
        required: true,
      ),
      CaseEditFieldConfig(
        fieldName: 'bench',
        label: 'Bench',
        type: CaseEditFieldType.dropdown,
        hintText: 'Select Bench',
        showSearch: true,
        searchHintText: 'Search bench...',
        required: true,
        isVisible: (values) => benchNames(values['high_court']).isNotEmpty,
        clearWhenHidden: true,
        dynamicItemsBuilder: (values) async =>
            _items(benchNames(values['high_court'])),
      ),
    ];
  }

  // ── Tribunal Court ─────────────────────────────────────────────────────

  static Future<List<CaseEditFieldConfig>> _tribunalFields() async {
    final results = await Future.wait([
      SupabaseRefFetchService.fetchTribunalLists(),
      SupabaseRefFetchService.fetchBenchLists(),
      SupabaseRefFetchService.fetchTribunalLocationLists(),
    ]);
    final tribunals = results[0];
    final benches = results[1];
    final locations = results[2];
    return _tribunalChainFields(
      tribunals: tribunals,
      benches: benches,
      locations: locations,
      tribunalItems: _items(tribunals.map((r) => _s(r, 'tribunal_name'))),
      tribunalLabel: 'Tribunal',
      tribunalHint: 'Select Tribunal',
      benchLabel: 'Bench',
      subBenchLabel: 'Sub Bench',
    );
  }

  // ── Consumer Forum ─────────────────────────────────────────────────────

  static Future<List<CaseEditFieldConfig>> _consumerForumFields(
    Case caseItem,
  ) async {
    final results = await Future.wait([
      SupabaseRefFetchService.fetchTribunalLists(),
      SupabaseRefFetchService.fetchConsumerForumStates(),
      SupabaseRefFetchService.fetchConsumerForumDistricts(),
    ]);
    final tribunals = results[0];
    final states = results[1];
    final districts = results[2];

    // The stored tribunal tells the forum level; show it as District /
    // State / National.
    final levelItems = <DropdownMenuItem<String>>[];
    for (final entry in _consumerTribunalPrefix.entries) {
      for (final t in tribunals) {
        final name = _s(t, 'tribunal_name');
        if (name.startsWith(entry.value)) {
          levelItems.add(
            DropdownMenuItem<String>(value: name, child: Text(entry.key)),
          );
        }
      }
    }

    // State and District levels use the e-Jagriti state / district lists
    // (consumer_forum_state / consumer_forum_district); National has none.
    bool usesStates(Object? tribunalName) {
      final name = (tribunalName ?? '').toString();
      return name.startsWith(_consumerTribunalPrefix['District']!) ||
          name.startsWith(_consumerTribunalPrefix['State']!);
    }

    bool isDistrictLevel(Object? tribunalName) => (tribunalName ?? '')
        .toString()
        .startsWith(_consumerTribunalPrefix['District']!);

    List<String> districtNames(Object? stateName) {
      final stateId = _idOf(states, 'state_name', stateName as String?);
      if (stateId == null) return const [];
      return [
        for (final d in districts)
          if (_s(d, 'state_id') == stateId) _s(d, 'district_name'),
      ];
    }

    return [
      CaseEditFieldConfig(
        fieldName: 'tribunal',
        label: 'Forum Level',
        type: CaseEditFieldType.dropdown,
        hintText: 'Select Forum Level',
        showSearch: true,
        searchHintText: 'Search...',
        dropdownItems: levelItems,
        required: true,
      ),
      CaseEditFieldConfig(
        fieldName: 'bench',
        label: 'State',
        type: CaseEditFieldType.dropdown,
        hintText: 'Select State',
        showSearch: true,
        searchHintText: 'Search state...',
        required: true,
        isVisible: (values) => usesStates(values['tribunal']),
        clearWhenHidden: true,
        dynamicItemsBuilder: (values) async => _items([
          ...states.map((r) => _s(r, 'state_name')),
          // A case saved before the e-Jagriti lists keeps its old state name
          // selectable so the dialog opens on it.
          if ((caseItem.bench ?? '').isNotEmpty) caseItem.bench!,
        ]),
      ),
      CaseEditFieldConfig(
        fieldName: 'sub_bench',
        label: 'District',
        type: CaseEditFieldType.dropdown,
        hintText: 'Select District',
        showSearch: true,
        searchHintText: 'Search district...',
        required: true,
        isVisible: (values) =>
            isDistrictLevel(values['tribunal']) &&
            districtNames(values['bench']).isNotEmpty,
        clearWhenHidden: true,
        dynamicItemsBuilder: (values) async => _items([
          ...districtNames(values['bench']),
          // Same for the old district, but only while the state is unchanged.
          if ((caseItem.subBench ?? '').isNotEmpty &&
              values['bench'] == caseItem.bench)
            caseItem.subBench!,
        ]),
      ),
    ];
  }

  /// tribunal → bench → sub-bench, each shown only when it has options and
  /// cleared when it stops applying (e.g. National has no benches).
  static List<CaseEditFieldConfig> _tribunalChainFields({
    required List<Map<String, dynamic>> tribunals,
    required List<Map<String, dynamic>> benches,
    List<Map<String, dynamic>> locations = const [],
    required List<DropdownMenuItem<String>> tribunalItems,
    required String tribunalLabel,
    required String tribunalHint,
    required String benchLabel,
    required String subBenchLabel,
  }) {
    // DRT / DRAT locations (tribunal_location_list.parent_id → tribunal).
    List<String> locationNames(Object? tribunalName) {
      final tribunalId = _idOf(
        tribunals,
        'tribunal_name',
        tribunalName as String?,
      );
      if (tribunalId == null) return const [];
      return [
        for (final l in locations)
          if (_s(l, 'parent_id') == tribunalId) _s(l, 'location_name'),
      ];
    }

    List<String> benchNames(Object? tribunalName) => _childNames(
      benches,
      parentType: 'tribunal_list',
      parentId: _idOf(tribunals, 'tribunal_name', tribunalName as String?),
    ).toList();

    List<String> subBenchNames(Object? tribunalName, Object? benchName) {
      final tribunalId = _idOf(
        tribunals,
        'tribunal_name',
        tribunalName as String?,
      );
      if (tribunalId == null || benchName == null) return const [];
      final benchRows = benches.where(
        (b) =>
            _s(b, 'parent_type') == 'tribunal_list' &&
            _s(b, 'parent_id') == tribunalId,
      );
      final benchId = _idOf(
        benchRows.toList(),
        'bench_name',
        benchName as String,
      );
      return _childNames(
        benches,
        parentType: 'zone_bench',
        parentId: benchId,
      ).toList();
    }

    return [
      CaseEditFieldConfig(
        fieldName: 'tribunal',
        label: tribunalLabel,
        type: CaseEditFieldType.dropdown,
        hintText: tribunalHint,
        showSearch: true,
        searchHintText: 'Search...',
        dropdownItems: tribunalItems,
        required: true,
      ),
      CaseEditFieldConfig(
        fieldName: 'tribunal_location',
        label: 'Location',
        type: CaseEditFieldType.dropdown,
        hintText: 'Select Location',
        showSearch: true,
        searchHintText: 'Search location...',
        required: true,
        isVisible: (values) => locationNames(values['tribunal']).isNotEmpty,
        clearWhenHidden: true,
        dynamicItemsBuilder: (values) async =>
            _items(locationNames(values['tribunal'])),
      ),
      CaseEditFieldConfig(
        fieldName: 'bench',
        label: benchLabel,
        type: CaseEditFieldType.dropdown,
        hintText: 'Select $benchLabel',
        showSearch: true,
        searchHintText: 'Search ${benchLabel.toLowerCase()}...',
        required: true,
        isVisible: (values) => benchNames(values['tribunal']).isNotEmpty,
        clearWhenHidden: true,
        dynamicItemsBuilder: (values) async =>
            _items(benchNames(values['tribunal'])),
      ),
      CaseEditFieldConfig(
        fieldName: 'sub_bench',
        label: subBenchLabel,
        type: CaseEditFieldType.dropdown,
        hintText: 'Select $subBenchLabel',
        showSearch: true,
        searchHintText: 'Search ${subBenchLabel.toLowerCase()}...',
        required: true,
        isVisible: (values) =>
            subBenchNames(values['tribunal'], values['bench']).isNotEmpty,
        clearWhenHidden: true,
        dynamicItemsBuilder: (values) async =>
            _items(subBenchNames(values['tribunal'], values['bench'])),
      ),
    ];
  }

  // ── District Court ─────────────────────────────────────────────────────

  static List<CaseEditFieldConfig> _districtCourtFields({
    required bool canCreateCourtComplex,
    VoidCallback? onAddCourtComplex,
  }) {
    Future<List<District>> districtsOf(String? state) async {
      if (state == null || state.isEmpty) return const [];
      final db = AppDatabase.instance;
      return (db.select(db.districts)
            ..where((t) => t.state.equals(state) & t.rowDeleted.equals(false)))
          .get();
    }

    return [
      CaseEditFieldConfig(
        fieldName: 'state',
        label: 'State',
        type: CaseEditFieldType.dropdown,
        hintText: 'Select State',
        showSearch: true,
        searchHintText: 'Search state...',
        dropdownItems: _items(indianStates),
        required: true,
      ),
      CaseEditFieldConfig(
        fieldName: 'district',
        label: 'District',
        type: CaseEditFieldType.dropdown,
        hintText: 'Select State First',
        showSearch: true,
        searchHintText: 'Search district...',
        required: true,
        dynamicItemsBuilder: (values) async {
          final districts = await districtsOf(values['state'] as String?);
          return _items(districts.map((d) => d.districtName ?? ''));
        },
      ),
      CaseEditFieldConfig(
        fieldName: 'court_complex',
        label: 'Court Complex',
        type: CaseEditFieldType.dropdown,
        hintText: 'Select District First',
        showSearch: true,
        searchHintText: 'Search court complex...',
        required: true,
        showAddButton: canCreateCourtComplex,
        addButtonText: 'Add New Court Complex',
        addButtonIcon: Icons.business_outlined,
        onAddPressed: canCreateCourtComplex ? onAddCourtComplex : null,
        dynamicItemsBuilder: (values) async {
          final districtName = values['district'] as String?;
          if (districtName == null || districtName.isEmpty) return const [];
          final districts = await districtsOf(values['state'] as String?);
          final district = districts
              .where((d) => d.districtName == districtName)
              .firstOrNull;
          if (district == null) return const [];
          // Court complexes are fetched straight from Supabase, filtered
          // server-side by district.
          final rows = await SupabaseRefFetchService.fetchCourtComplexes(
            districtId: district.id,
          );
          return _items(rows.map((r) => _s(r, 'court_complex_name')));
        },
      ),
    ];
  }
}
