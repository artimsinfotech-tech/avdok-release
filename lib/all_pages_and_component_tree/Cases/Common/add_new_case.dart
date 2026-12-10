import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/widgets/custom_dropdown.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../Global/Constants/states.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/functions/user_permission.dart';
import '../../../Global/functions/notification_recipients.dart';
import '../../../database/database.dart';
import '../../../database/local_to_cloud.dart';
import '../../../services/globals.dart';
import '../../../services/supabase_storage_service.dart';
import '../../../services/supabase_ref_fetch_service.dart';
import '../../Master/Clients/Common/add_or_edit_client.dart';
import '../../../Global/Components/section_card.dart';
import 'package:avdok/services/subscription_guard.dart';

/// Supreme Court case types are linked to its fixed court ID; other courts
/// use the selected court complex ID from the parent list.
const supremeCourtParentId = '97a08256-fe00-5581-9bef-4f9d139e8b64';

bool caseTypeMatchesJurisdiction(
  String? parentsJson, {
  required String? court,
  required String? courtComplexId,
  String? benchId,
  String? highCourtId,
  List<String>? highCourtBenchIds,
  String? tribunalId,
  String? tribunalBenchId,
  String? tribunalSubBenchId,
  List<String>? tribunalBenchIds,
}) {
  if (court == null || parentsJson == null) return false;
  try {
    final parents = jsonDecode(parentsJson);
    if (parents is! Map) return false;
    if (court == 'Supreme Court') {
      final courts = parents['court'];
      return courts is List && courts.contains(supremeCourtParentId);
    }
    if (court == 'High Court') {
      final zoneBenches = parents['zone_bench'];
      if (zoneBenches is! List) return false;
      // 1. If a specific bench is selected, filter by that bench ID
      if (benchId != null && zoneBenches.contains(benchId)) {
        return true;
      }
      // 2. If the high court ID itself is directly listed in zone_bench
      if (highCourtId != null && zoneBenches.contains(highCourtId)) {
        return true;
      }
      // 3. If high court is selected and bench is not yet selected,
      // match any bench belonging to this high court
      if (benchId == null &&
          highCourtBenchIds != null &&
          highCourtBenchIds.isNotEmpty) {
        return highCourtBenchIds.any((id) => zoneBenches.contains(id));
      }
      return false;
    }
    if (court == 'Tribunal Court' || court == 'Consumer Forum') {
      if (tribunalId == null) return false;

      final parentId = tribunalSubBenchId ?? tribunalBenchId ?? tribunalId;
      return parents.values.any((ids) => ids is List && ids.contains(parentId));
    }
    final complexes = parents['court_complex'];
    return courtComplexId != null &&
        complexes is List &&
        complexes.contains(courtComplexId);
  } on FormatException {
    return false;
  }
}

class AddNewCase extends StatefulWidget {
  final VoidCallback? onCreated;

  const AddNewCase({super.key, this.onCreated});

  @override
  State<AddNewCase> createState() => _AddNewCaseState();
}

class _AddNewCaseState extends State<AddNewCase> {
  final _formKey = GlobalKey<FormState>();
  bool _isSaving = false;

  // Case Identification & Jurisdiction
  String? _selectedCourt;
  DateTime? _selectedCaseFilingDate;
  String? _selectedCaseType;
  final _caseNumberController = TextEditingController();
  final _diaryNoController = TextEditingController();
  final _cnrNumberController = TextEditingController();

  // Jurisdiction / Court Details
  String? _selectedState;
  String? _selectedDistrict;
  String? _selectedCourtComplex;
  String? _selectedHighCourt;
  String? _selectedBench;
  final _courtNumberController = TextEditingController();
  final _judgeController = TextEditingController();

  // Investigation Details
  final _policeStationController = TextEditingController();
  final _investigationOfficerController = TextEditingController();
  final _underSectionController = TextEditingController();
  final _firNumberController = TextEditingController();
  final _investigationOfficerContactController = TextEditingController();

  // ── Court reference dropdown data (fetched straight from Supabase) ─────
  //
  // The court reference tables (case_type, high_court_list, bench_list,
  // court_complex) are no longer mirrored in local Drift (schema v124) —
  // every dropdown below loads its rows live from Supabase through
  // [SupabaseRefFetchService] and shows its own loading state inside the
  // field while the filtered fetch is in flight.
  List<Map<String, dynamic>> _caseTypes = [];
  List<Map<String, dynamic>> _highCourts = [];
  List<Map<String, dynamic>> _benches = [];
  List<Map<String, dynamic>> _courtComplexes = [];

  bool _isLoadingCaseTypes = false;
  bool _isLoadingHighCourts = true;
  bool _isLoadingBenches = false;
  bool _isLoadingCourtComplexes = false;
  String? _caseTypesError;
  String? _highCourtsError;
  String? _benchesError;
  String? _courtComplexesError;

  // Monotonic fetch tokens: only the latest request may publish its result,
  // so a slow response can never undo a newer filter change.
  int _caseTypesFetchToken = 0;
  int _highCourtsFetchToken = 0;
  int _benchesFetchToken = 0;
  int _courtComplexesFetchToken = 0;

  // Consumer Forum level (Consumer Forum): 'State' or 'National'
  // The level picks which consumer tribunal (DCDRC / SCDRC / NCDRC) is used;
  // the rest reuses the Tribunal state below and saves into the same
  // tribunal / bench / sub_bench columns.
  String? _selectedConsumerForumLevel;

  // Consumer Forum State / District (State and District levels). Rows come
  // from Supabase `consumer_forum_state` / `consumer_forum_district`
  // (e-Jagriti SCDRC / DCDRC lists). The chosen names are saved into the
  // existing `bench` (state) and `sub_bench` (district) columns.
  String? _selectedConsumerState;
  List<Map<String, dynamic>> _consumerStates = [];
  bool _isLoadingConsumerStates = false;
  String? _consumerStatesError;
  int _consumerStatesFetchToken = 0;

  String? _selectedConsumerDistrict;
  List<Map<String, dynamic>> _consumerDistricts = [];
  bool _isLoadingConsumerDistricts = false;
  String? _consumerDistrictsError;
  int _consumerDistrictsFetchToken = 0;

  bool get _usesConsumerStateList =>
      _selectedCourt == 'Consumer Forum' &&
      (_selectedConsumerForumLevel == 'State' ||
          _selectedConsumerForumLevel == 'District');

  /// State / District levels need their State (and District) picked before
  /// the case type list is meaningful.
  bool get _consumerSelectionIncomplete {
    if (!_usesConsumerStateList) return false;
    if (_selectedConsumerState == null) return true;
    return _selectedConsumerForumLevel == 'District' &&
        _selectedConsumerDistrict == null;
  }

  void _clearConsumerStateAndDistrict() {
    _selectedConsumerState = null;
    _consumerStates = [];
    _consumerStatesFetchToken++;
    _isLoadingConsumerStates = false;
    _consumerStatesError = null;
    _selectedConsumerDistrict = null;
    _consumerDistricts = [];
    _consumerDistrictsFetchToken++;
    _isLoadingConsumerDistricts = false;
    _consumerDistrictsError = null;
  }

  /// Tribunal-name prefix in `tribunal_list` for each Consumer Forum level.
  static const _consumerForumTribunalPrefix = {
    'District': 'DCDRC',
    'State': 'SCDRC',
    'National': 'NCDRC',
  };

  /// Tribunal Court and Consumer Forum share the tribunal → bench → sub-bench
  /// selection, case-type matching and save columns.
  bool get _isTribunalFlow =>
      _selectedCourt == 'Tribunal Court' || _selectedCourt == 'Consumer Forum';

  // Tribunal & Bench state (Tribunal Court)
  String? _selectedTribunal;
  List<Map<String, dynamic>> _tribunals = [];
  bool _isLoadingTribunals = false;
  String? _tribunalsError;
  int _tribunalsFetchToken = 0;

  String? _selectedTribunalBench;
  List<Map<String, dynamic>> _tribunalBenches = [];
  bool _isLoadingTribunalBenches = false;
  String? _tribunalBenchesError;
  int _tribunalBenchesFetchToken = 0;

  String? _selectedTribunalSubBench;
  List<Map<String, dynamic>> _tribunalSubBenches = [];
  bool _isLoadingTribunalSubBenches = false;
  String? _tribunalSubBenchesError;
  int _tribunalSubBenchesFetchToken = 0;

  // DRT / DRAT location (tribunal_location_list, parent = tribunal_list.id).
  // Only tribunals that have locations show this dropdown; it is mandatory
  // whenever it is shown.
  String? _selectedTribunalLocation;
  List<Map<String, dynamic>> _tribunalLocations = [];
  bool _isLoadingTribunalLocations = false;
  String? _tribunalLocationsError;
  int _tribunalLocationsFetchToken = 0;

  /// "DRT Location" / "DRAT Location" — the abbreviation is the first word of
  /// the selected tribunal's name (e.g. "DRT (Debts Recovery Tribunal)").
  String get _tribunalLocationTitle {
    final name = _tribunals
        .where((t) => _refString(t, 'id') == _selectedTribunal)
        .map((t) => _refString(t, 'tribunal_name'))
        .firstOrNull;
    final abbreviation = (name ?? '').trim().split(' ').first;
    return abbreviation.isEmpty ? 'Location' : '$abbreviation Location';
  }

  String get _tribunalBenchKind {
    if (_tribunalBenches.isNotEmpty) {
      final kind = _refString(_tribunalBenches.first, 'kind');
      if (kind != null && kind.trim().isNotEmpty) return kind.trim();
    }
    return 'Bench';
  }

  String get _tribunalSubBenchKind {
    if (_tribunalSubBenches.isNotEmpty) {
      final kind = _refString(_tribunalSubBenches.first, 'kind');
      if (kind != null && kind.trim().isNotEmpty) return kind.trim();
    }
    return 'District Commission';
  }

  String? _refString(Map<String, dynamic> row, String key) =>
      row[key]?.toString();

  // --- Case type matching (against Supabase `parents_json`) ----------------
  // Case types arrive from Supabase with `parents_json` already normalised to
  // a JSON-encoded string by [SupabaseRefFetchService.fetchCaseTypes]; decode
  // once per id and cache so filtering stays cheap across rebuilds.
  final Map<String, Map?> _caseTypeParentsCache = {};

  Map? _decodedCaseTypeParents(Map<String, dynamic> type) {
    final id = _refString(type, 'id') ?? '';
    if (id.isEmpty) return null;
    if (_caseTypeParentsCache.containsKey(id)) {
      return _caseTypeParentsCache[id];
    }
    Map? map;
    try {
      final parentsJson = type['parents_json'];
      final decoded = parentsJson == null
          ? null
          : jsonDecode(parentsJson as String);
      if (decoded is Map) map = decoded;
    } on FormatException {
      map = null;
    }
    _caseTypeParentsCache[id] = map;
    return map;
  }

  bool _typeMatchesJurisdiction(
    Map? parents, {
    required String? court,
    required String? courtComplexId,
    String? benchId,
    String? highCourtId,
    required Set<String> benchIdSet,
    String? tribunalId,
    String? tribunalBenchId,
    String? tribunalSubBenchId,
  }) {
    if (court == null || parents == null) return false;
    if (court == 'Supreme Court') {
      final courts = parents['court'];
      return courts is List && courts.contains(supremeCourtParentId);
    }
    if (court == 'High Court') {
      final zoneBenches = parents['zone_bench'];
      if (zoneBenches is! List) return false;
      if (benchId != null && zoneBenches.contains(benchId)) return true;
      if (highCourtId != null && zoneBenches.contains(highCourtId)) return true;
      if (benchId == null && benchIdSet.isNotEmpty) {
        return benchIdSet.any(zoneBenches.contains);
      }
      return false;
    }
    if (court == 'Tribunal Court' || court == 'Consumer Forum') {
      if (tribunalId == null) return false;

      final parentId = tribunalSubBenchId ?? tribunalBenchId ?? tribunalId;
      return parents.values.any((ids) => ids is List && ids.contains(parentId));
    }
    final complexes = parents['court_complex'];
    return courtComplexId != null &&
        complexes is List &&
        complexes.contains(courtComplexId);
  }

  /// Case types whose `parents_json` jurisdiction matches the current
  /// selection. Recomputed from cached decoded parents.
  List<Map<String, dynamic>> get _visibleCaseTypes {
    final benchIdSet = _benches
        .map((bench) => _refString(bench, 'id'))
        .whereType<String>()
        .toSet();
    return _caseTypes.where((type) {
      return _typeMatchesJurisdiction(
        _decodedCaseTypeParents(type),
        court: _selectedCourt,
        courtComplexId: _selectedCourtComplex,
        benchId: _selectedBench,
        highCourtId: _selectedHighCourt,
        benchIdSet: benchIdSet,
        tribunalId: _selectedTribunal,
        tribunalBenchId: _selectedTribunalBench,
        tribunalSubBenchId: _selectedTribunalSubBench,
      );
    }).toList();
  }

  void _clearInvalidCaseType() {
    if (_selectedCaseType != null &&
        !_visibleCaseTypes.any(
          (type) => _refString(type, 'id') == _selectedCaseType,
        )) {
      _selectedCaseType = null;
    }
  }

  String _getCaseTypeHintText() {
    if (_caseTypesError != null) return 'Load failed — tap to retry';
    if (_isLoadingCaseTypes) return 'Loading case types…';
    if (_selectedCourt == 'Supreme Court') {
      return _visibleCaseTypes.isEmpty
          ? 'No case types available'
          : 'Select Case Type';
    }
    if (_selectedCourt == 'High Court') {
      if (_selectedHighCourt == null) {
        return 'Select High Court First';
      }
      if (_isLoadingBenches) return 'Loading case types…';
      if (_selectedBench == null && _benches.isNotEmpty) {
        return 'Select Bench First';
      }
      return _visibleCaseTypes.isEmpty
          ? 'No case types available'
          : 'Select Case Type';
    }
    if (_isTribunalFlow) {
      if (_selectedTribunal == null) {
        return _selectedCourt == 'Consumer Forum'
            ? 'Select Forum First'
            : 'Select Tribunal First';
      }
      if (_isLoadingTribunalLocations) return 'Loading case types…';
      if (_consumerSelectionIncomplete) {
        return _selectedConsumerState == null
            ? 'Select State First'
            : 'Select District First';
      }
      if (_selectedTribunalLocation == null && _tribunalLocations.isNotEmpty) {
        return 'Select $_tribunalLocationTitle First';
      }
      if (_isLoadingTribunalBenches) return 'Loading case types…';
      if (_selectedTribunalBench == null && _tribunalBenches.isNotEmpty) {
        return 'Select $_tribunalBenchKind First';
      }
      if (_selectedTribunalSubBench == null && _tribunalSubBenches.isNotEmpty) {
        return 'Select $_tribunalSubBenchKind First';
      }
      return _visibleCaseTypes.isEmpty
          ? 'No case types available'
          : 'Select Case Type';
    }
    if (_selectedCourtComplex == null) {
      return 'Select Court Complex First';
    }
    return _visibleCaseTypes.isEmpty
        ? 'No case types available'
        : 'Select Case Type';
  }

  /// Case Type field visibility: the field only renders while it has
  /// something meaningful to show — while the filtered fetch is in flight,
  /// on a load error (so the retry hint stays reachable), or when the
  /// current jurisdiction filter produced at least one case type. When the
  /// case-type list is empty the field is not rendered at all, mirroring
  /// how the Bench dropdown below is hidden when its filter is empty.
  bool get _showCaseTypeField {
    if (_selectedCourt == 'District Court') {
      if (_selectedCourtComplex == null) return false;
      return _isLoadingCaseTypes || _visibleCaseTypes.isNotEmpty;
    }
    if (_selectedCourt == 'High Court') {
      if (_selectedHighCourt == null) return false;
      if (_benches.isNotEmpty && _selectedBench == null) return false;
      return _isLoadingCaseTypes || _visibleCaseTypes.isNotEmpty;
    }
    if (_isTribunalFlow) {
      if (_selectedTribunal == null) return false;
      if (_consumerSelectionIncomplete) return false;
      if (_tribunalLocations.isNotEmpty && _selectedTribunalLocation == null) {
        return false;
      }
      if (_tribunalBenches.isNotEmpty && _selectedTribunalBench == null) {
        return false;
      }
      if (_tribunalSubBenches.isNotEmpty && _selectedTribunalSubBench == null) {
        return false;
      }
      return _isLoadingCaseTypes || _visibleCaseTypes.isNotEmpty;
    }
    if (_selectedCourt == 'Supreme Court') {
      return _isLoadingCaseTypes || _visibleCaseTypes.isNotEmpty;
    }
    return false;
  }

  List<District> _districts = [];

  // Case Status & Verdict
  String? _selectedCaseStatus;
  DateTime? _selectedDecisionDate;
  String? _selectedVerdict;

  // Final Order Judgement File
  String? _finalOrderFileName;
  String? _finalOrderFilePath;
  Uint8List? _finalOrderFileBytes;
  bool _isPickingFinalOrder = false;

  // Proceedings & Representation
  String? _selectedCourtProceeding; // 'Applicant' or 'Respondent'
  String? _selectedApplicantClientId;
  String? _selectedApplicantAdvocateId;
  String? _selectedRespondentClientId;
  String? _selectedRespondentAdvocateId;
  final _respondentNameController = TextEditingController();
  final _respondentAddressController = TextEditingController();
  final _respondentContactController = TextEditingController();
  final _respondentAdvocateNameController = TextEditingController();
  final _applicantNameController = TextEditingController();
  final _applicantAddressController = TextEditingController();
  final _applicantContactController = TextEditingController();
  final _applicantAdvocateNameController = TextEditingController();

  // Proceedings dropdown data
  List<Client> _clients = [];
  List<AppUser> _advocates = [];
  bool _isLoadingProceedingsData = true;

  // Permission flags
  bool _canCreateClient = false;
  bool _canViewAllAdvocates = false;

  // Stream subscriptions for real-time updates (districts + clients remain
  // drift-backed; the reference tables now come straight from Supabase).
  StreamSubscription<List<District>>? _districtsSubscription;
  StreamSubscription<List<Client>>? _clientsSubscription;

  // Hearings data
  final List<Map<String, dynamic>> _hearings = [];

  // --- Perf: persistent controllers for read-only date fields ------------
  // Creating `TextEditingController(text: ...)` inside `build()` allocates a
  // new controller on every rebuild, leaks the old ones, and forces the
  // underlying `TextFormField` to detach/attach each frame. These live on the
  // State instead and are only updated when the date actually changes.
  final _caseFilingDateController = TextEditingController();
  final _decisionDateController = TextEditingController();

  String _formatDate(DateTime? date) =>
      date == null ? '' : DateFormat('dd/MM/yyyy').format(date);

  Future<void> _selectDecisionDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDecisionDate ?? DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      initialEntryMode: DatePickerEntryMode.calendarOnly,
    );
    if (picked != null) {
      setState(() {
        _selectedDecisionDate = picked;
        _decisionDateController.text = _formatDate(picked);
      });
    }
  }

  Future<void> _pickFinalOrderPdf() async {
    setState(() => _isPickingFinalOrder = true);

    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        allowMultiple: false,
        withData: true,
      );

      if (result == null || result.files.isEmpty) return;

      final selectedFile = result.files.first;
      if (kIsWeb && selectedFile.bytes == null) {
        ToastService.show(
          'Could not read the selected PDF. Please try again.',
          type: ToastType.error,
        );
        return;
      }
      if (!kIsWeb && selectedFile.path == null) {
        ToastService.show(
          'Could not access the selected PDF. Please try again.',
          type: ToastType.error,
        );
        return;
      }

      if (!mounted) return;
      setState(() {
        _finalOrderFileName = selectedFile.name;
        _finalOrderFilePath = selectedFile.path;
        _finalOrderFileBytes = selectedFile.bytes;
      });
    } catch (e) {
      if (mounted) {
        ToastService.show('Failed to pick file: $e', type: ToastType.error);
      }
    } finally {
      if (mounted) {
        setState(() => _isPickingFinalOrder = false);
      }
    }
  }

  Future<String?> _uploadFileWeb(String storagePath, Uint8List bytes) async {
    try {
      final mimeType = SupabaseStorageService.inferContentType(storagePath);
      final url = await SupabaseStorageService.uploadFile(
        objectKey: storagePath,
        bytes: bytes,
        contentType: mimeType,
      );
      debugPrint('Web Upload Success! URL: $url');
      return url;
    } catch (e) {
      debugPrint('Web Upload Error: $e');
      if (mounted) {
        ToastService.show('File upload failed: $e', type: ToastType.error);
      }
      rethrow;
    }
  }

  Widget _buildFilePicker({
    required String title,
    required String? fileName,
    required VoidCallback onTap,
    required ThemeData theme,
    required ColorScheme colorScheme,
    bool isLoading = false,
    bool isRequired = false,
  }) {
    bool isHovered = false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        RichText(
          text: TextSpan(
            text: title,
            children: isRequired
                ? [
                    TextSpan(
                      text: ' *',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Colors.red,
                      ),
                    ),
                  ]
                : [],
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
        ),
        const SizedBox(height: 6),
        StatefulBuilder(
          builder: (context, setState) {
            return MouseRegion(
              cursor: isLoading
                  ? SystemMouseCursors.basic
                  : SystemMouseCursors.click,
              hitTestBehavior: HitTestBehavior.opaque,
              onEnter: (_) =>
                  !isLoading ? setState(() => isHovered = true) : null,
              onExit: (_) =>
                  !isLoading ? setState(() => isHovered = false) : null,
              child: GestureDetector(
                onTap: isLoading ? null : onTap,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  height: AppBreakpoints.isCompact(context) ? 40 : 35,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: isLoading
                        ? colorScheme.outline.withValues(alpha: 0.5)
                        : isHovered
                        ? colorScheme.outline.withValues(alpha: 1)
                        : colorScheme.outline.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      if (isLoading)
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              colorScheme.tertiary,
                            ),
                          ),
                        )
                      else
                        Icon(
                          CupertinoIcons.doc_fill,
                          size: 16,
                          color: fileName != null
                              ? colorScheme.tertiary
                              : colorScheme.onSurface.withValues(alpha: 0.4),
                        ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isLoading
                              ? 'Picking file...'
                              : fileName ?? 'Tap to select PDF',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: fileName != null || isLoading
                                ? colorScheme.onSurface
                                : colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (!isLoading)
                        Icon(
                          CupertinoIcons.arrow_up_doc,
                          size: 14,
                          color: colorScheme.onSurface.withValues(alpha: 0.4),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  void _addHearing() {
    if (_selectedCaseFilingDate == null) {
      ToastService.show(
        'Please select a Case Filing Date first',
        type: ToastType.error,
      );
      return;
    }
    setState(() {
      _hearings.add({
        'id': DateTime.now().millisecondsSinceEpoch.toString(),
        'date': null,
        'mode': null,
        'summary': TextEditingController(),
        'dateController': TextEditingController(),
      });
    });
  }

  void _removeHearing(String id) {
    setState(() {
      final index = _hearings.indexWhere((hearing) => hearing['id'] == id);
      if (index != -1) {
        (_hearings[index]['summary'] as TextEditingController?)?.dispose();
        (_hearings[index]['dateController'] as TextEditingController?)
            ?.dispose();
        _hearings.removeAt(index);
      }
    });
  }

  Future<void> _selectHearingDate(int index) async {
    final DateTime firstDate = _selectedCaseFilingDate ?? DateTime(1900);
    // Hearings may be in the future (the next hearing date). Only a closed
    // case is capped, at its decision date.
    final DateTime lastDate =
        _selectedCaseStatus == 'Closed' && _selectedDecisionDate != null
        ? _selectedDecisionDate!
        : DateTime(2100);
    DateTime initialDate = _hearings[index]['date'] ?? DateTime.now();
    if (initialDate.isAfter(lastDate)) initialDate = lastDate;
    if (initialDate.isBefore(firstDate)) initialDate = firstDate;
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      initialEntryMode: DatePickerEntryMode.calendarOnly,
    );
    if (picked != null) {
      // Check for duplicate date
      final bool isDuplicate = _hearings.any(
        (hearing) =>
            hearing['date'] != null &&
            hearing['date']!.year == picked.year &&
            hearing['date']!.month == picked.month &&
            hearing['date']!.day == picked.day &&
            hearing['id'] != _hearings[index]['id'], // Exclude current hearing
      );

      if (isDuplicate) {
        ToastService.show(
          'Same date already used. Please select a different date.',
          type: ToastType.error,
        );
        return;
      }

      setState(() {
        _hearings[index]['date'] = picked;
        final dateController =
            _hearings[index]['dateController'] as TextEditingController?;
        dateController?.text = _formatDate(picked);
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _loadProceedingsData();
    _checkPermissions();
    _fetchCaseTypes();
    _fetchHighCourts();
    _fetchTribunals();
    _subscribeToDistricts();
    _subscribeToClients();
  }

  Future<void> _checkPermissions() async {
    try {
      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      if (isAdmin) {
        if (mounted) {
          setState(() {
            _canCreateClient = true;
            _canViewAllAdvocates = true;
          });
        }
        return;
      }

      final clientPermission = await userPermission('client');
      final casePermission = await userPermission('cases');

      if (mounted) {
        setState(() {
          _canCreateClient = clientPermission.hasCanCreate;
          _canViewAllAdvocates = casePermission.hasCanViewAll;
        });
      }
    } catch (e) {
      debugPrint('Error checking permissions: $e');
      if (mounted) {
        setState(() {
          _canCreateClient = false;
          _canViewAllAdvocates = false;
        });
      }
    }
  }

  // ── Supabase-backed reference fetches ───────────────────────────────────
  // Each fetch is guarded by a monotonic token so a slower response for an
  // older filter can never overwrite the result of a newer one (both the
  // late-arriving write AND the late-arriving error are discarded by the
  // token check). Failures set the per-dropdown error flag and keep the
  // loading flag off so the user can tap the field to retry.

  Future<void> _fetchCaseTypes() async {
    final token = ++_caseTypesFetchToken;
    if (mounted) {
      setState(() {
        _isLoadingCaseTypes = true;
        _caseTypesError = null;
      });
    }
    try {
      final parentIds = <String>[];
      var parentKeys = <String>['court_complex'];
      if (_selectedCourt == 'Supreme Court') {
        parentIds.add(supremeCourtParentId);
        parentKeys = ['court'];
      } else if (_selectedCourt == 'High Court') {
        parentKeys = ['zone_bench'];
        if (_selectedBench != null) {
          parentIds.add(_selectedBench!);
        } else {
          parentIds.addAll(
            _benches.map((row) => _refString(row, 'id')).whereType<String>(),
          );
        }
        if (_selectedHighCourt != null) parentIds.add(_selectedHighCourt!);
      } else if (_isTribunalFlow) {
        parentKeys = [
          'tribunal',
          'zone_bench',
          'state',
          'state_commission',
          'district_commission',
          'bench',
        ];
        final parentId =
            _selectedTribunalSubBench ??
            _selectedTribunalBench ??
            _selectedTribunal;
        if (parentId != null) parentIds.add(parentId);
      } else if (_selectedCourt == 'District Court') {
        parentKeys = ['court_complex'];
        if (_selectedCourtComplex != null) {
          parentIds.add(_selectedCourtComplex!);
        }
      } else if (_selectedCourtComplex != null) {
        parentIds.add(_selectedCourtComplex!);
      }
      final rows = await SupabaseRefFetchService.fetchCaseTypes(
        parentIds: parentIds,
        parentKeys: parentKeys,
      );
      if (!mounted || token != _caseTypesFetchToken) return;
      setState(() {
        _caseTypes = rows;
        _caseTypeParentsCache.clear();
        _clearInvalidCaseType();
        _isLoadingCaseTypes = false;
      });
    } catch (e) {
      debugPrint('AddNewCase: failed to fetch case types: $e');
      if (!mounted || token != _caseTypesFetchToken) return;
      setState(() {
        _isLoadingCaseTypes = false;
        _caseTypesError = e.toString();
        _clearInvalidCaseType();
      });
    }
  }

  Future<void> _fetchHighCourts() async {
    final token = ++_highCourtsFetchToken;
    if (mounted) {
      setState(() {
        _isLoadingHighCourts = true;
        _highCourtsError = null;
      });
    }
    try {
      final rows = await SupabaseRefFetchService.fetchHighCourtLists();
      if (!mounted || token != _highCourtsFetchToken) return;
      setState(() {
        _highCourts = rows;
        _isLoadingHighCourts = false;
        // Clear the selection if it no longer exists in the fresh list.
        if (_selectedHighCourt != null &&
            !_highCourts.any(
              (e) => _refString(e, 'id') == _selectedHighCourt,
            )) {
          _selectedHighCourt = null;
          _selectedBench = null;
          _benches = [];
        }
        _clearInvalidCaseType();
      });
    } catch (e) {
      debugPrint('AddNewCase: failed to fetch high courts: $e');
      if (!mounted || token != _highCourtsFetchToken) return;
      setState(() {
        _isLoadingHighCourts = false;
        _highCourtsError = e.toString();
      });
    }
  }

  /// Fetches the benches of the selected High Court (filtered server-side by
  /// parent_type = 'high_court_list' and parent_id).
  Future<void> _fetchBenches() async {
    final selectedHighCourt = _selectedHighCourt;
    if (selectedHighCourt == null) {
      if (mounted) {
        setState(() {
          _benches = [];
          _isLoadingBenches = false;
          _benchesError = null;
        });
      } else {
        _benches = [];
      }
      return;
    }

    final token = ++_benchesFetchToken;
    if (mounted) {
      setState(() {
        _isLoadingBenches = true;
        _benchesError = null;
      });
    }
    try {
      final rows = await SupabaseRefFetchService.fetchBenchLists(
        parentId: selectedHighCourt,
        parentType: 'high_court_list',
      );
      if (!mounted || token != _benchesFetchToken) return;
      setState(() {
        _benches = rows;
        _isLoadingBenches = false;
        // If only one bench exists for this High Court, auto-select it.
        if (_benches.length == 1) {
          _selectedBench = _refString(_benches.first, 'id');
        } else if (_selectedBench != null &&
            !_benches.any((e) => _refString(e, 'id') == _selectedBench)) {
          _selectedBench = null;
        }
        _clearInvalidCaseType();
      });
      _fetchCaseTypes();
    } catch (e) {
      debugPrint('AddNewCase: failed to fetch benches: $e');
      if (!mounted || token != _benchesFetchToken) return;
      setState(() {
        _isLoadingBenches = false;
        _benchesError = e.toString();
        _clearInvalidCaseType();
      });
    }
  }

  Future<void> _fetchTribunals() async {
    final token = ++_tribunalsFetchToken;
    if (mounted) {
      setState(() {
        _isLoadingTribunals = true;
        _tribunalsError = null;
      });
    }
    try {
      final rows = await SupabaseRefFetchService.fetchTribunalLists();
      if (!mounted || token != _tribunalsFetchToken) return;
      setState(() {
        _tribunals = rows;
        _isLoadingTribunals = false;
        if (_selectedTribunal != null &&
            !_tribunals.any((e) => _refString(e, 'id') == _selectedTribunal)) {
          _selectedTribunal = null;
          _selectedTribunalBench = null;
          _tribunalBenches = [];
          _selectedTribunalSubBench = null;
          _tribunalSubBenches = [];
          _selectedTribunalLocation = null;
          _tribunalLocations = [];
        }
        _clearInvalidCaseType();
      });
    } catch (e) {
      debugPrint('AddNewCase: failed to fetch tribunals: $e');
      if (!mounted || token != _tribunalsFetchToken) return;
      setState(() {
        _isLoadingTribunals = false;
        _tribunalsError = e.toString();
        _clearInvalidCaseType();
      });
    }
  }

  Future<void> _fetchTribunalLocations() async {
    final selectedTribunal = _selectedTribunal;
    if (selectedTribunal == null) {
      if (mounted) {
        setState(() {
          _tribunalLocations = [];
          _selectedTribunalLocation = null;
          _isLoadingTribunalLocations = false;
          _tribunalLocationsError = null;
        });
      } else {
        _tribunalLocations = [];
      }
      return;
    }

    final token = ++_tribunalLocationsFetchToken;
    if (mounted) {
      setState(() {
        _isLoadingTribunalLocations = true;
        _tribunalLocationsError = null;
      });
    }
    try {
      final rows = await SupabaseRefFetchService.fetchTribunalLocationLists(
        parentId: selectedTribunal,
      );
      if (!mounted || token != _tribunalLocationsFetchToken) return;
      setState(() {
        _tribunalLocations = rows;
        _isLoadingTribunalLocations = false;
        if (_selectedTribunalLocation != null &&
            !_tribunalLocations.any(
              (e) => _refString(e, 'id') == _selectedTribunalLocation,
            )) {
          _selectedTribunalLocation = null;
        }
        _clearInvalidCaseType();
      });
    } catch (e) {
      debugPrint('AddNewCase: failed to fetch tribunal locations: $e');
      if (!mounted || token != _tribunalLocationsFetchToken) return;
      setState(() {
        _isLoadingTribunalLocations = false;
        _tribunalLocationsError = e.toString();
        _clearInvalidCaseType();
      });
    }
  }

  Future<void> _fetchTribunalBenches() async {
    final selectedTribunal = _selectedTribunal;
    if (selectedTribunal == null) {
      if (mounted) {
        setState(() {
          _tribunalBenches = [];
          _isLoadingTribunalBenches = false;
          _tribunalBenchesError = null;
        });
      } else {
        _tribunalBenches = [];
      }
      return;
    }

    final token = ++_tribunalBenchesFetchToken;
    if (mounted) {
      setState(() {
        _isLoadingTribunalBenches = true;
        _tribunalBenchesError = null;
      });
    }
    try {
      final rows = await SupabaseRefFetchService.fetchBenchLists(
        parentId: selectedTribunal,
        parentType: 'tribunal_list',
      );
      if (!mounted || token != _tribunalBenchesFetchToken) return;
      setState(() {
        _tribunalBenches = rows;
        _isLoadingTribunalBenches = false;
        if (_tribunalBenches.length == 1) {
          _selectedTribunalBench = _refString(_tribunalBenches.first, 'id');
        } else if (_selectedTribunalBench != null &&
            !_tribunalBenches.any(
              (e) => _refString(e, 'id') == _selectedTribunalBench,
            )) {
          _selectedTribunalBench = null;
        }
        _clearInvalidCaseType();
      });
      if (_selectedTribunalBench != null) {
        _fetchTribunalSubBenches();
        _fetchCaseTypes();
      }
    } catch (e) {
      debugPrint('AddNewCase: failed to fetch tribunal benches: $e');
      if (!mounted || token != _tribunalBenchesFetchToken) return;
      setState(() {
        _isLoadingTribunalBenches = false;
        _tribunalBenchesError = e.toString();
        _clearInvalidCaseType();
      });
    }
  }

  Future<void> _fetchTribunalSubBenches() async {
    final selectedBench = _selectedTribunalBench;
    if (selectedBench == null) {
      if (mounted) {
        setState(() {
          _tribunalSubBenches = [];
          _isLoadingTribunalSubBenches = false;
          _tribunalSubBenchesError = null;
        });
      } else {
        _tribunalSubBenches = [];
      }
      return;
    }

    final token = ++_tribunalSubBenchesFetchToken;
    if (mounted) {
      setState(() {
        _isLoadingTribunalSubBenches = true;
        _tribunalSubBenchesError = null;
      });
    }
    try {
      final rows = await SupabaseRefFetchService.fetchBenchLists(
        parentId: selectedBench,
        parentType: 'zone_bench',
      );
      if (!mounted || token != _tribunalSubBenchesFetchToken) return;
      setState(() {
        _tribunalSubBenches = rows;
        _isLoadingTribunalSubBenches = false;
        if (_tribunalSubBenches.length == 1) {
          _selectedTribunalSubBench = _refString(
            _tribunalSubBenches.first,
            'id',
          );
        } else if (_selectedTribunalSubBench != null &&
            !_tribunalSubBenches.any(
              (e) => _refString(e, 'id') == _selectedTribunalSubBench,
            )) {
          _selectedTribunalSubBench = null;
        }
        _clearInvalidCaseType();
      });
      if (_selectedTribunalSubBench != null) _fetchCaseTypes();
    } catch (e) {
      debugPrint('AddNewCase: failed to fetch tribunal sub-benches: $e');
      if (!mounted || token != _tribunalSubBenchesFetchToken) return;
      setState(() {
        _isLoadingTribunalSubBenches = false;
        _tribunalSubBenchesError = e.toString();
        _clearInvalidCaseType();
      });
    }
  }

  Future<void> _fetchConsumerForumStates() async {
    final token = ++_consumerStatesFetchToken;
    if (mounted) {
      setState(() {
        _isLoadingConsumerStates = true;
        _consumerStatesError = null;
      });
    }
    try {
      final rows = await SupabaseRefFetchService.fetchConsumerForumStates();
      if (!mounted || token != _consumerStatesFetchToken) return;
      setState(() {
        _consumerStates = rows;
        _isLoadingConsumerStates = false;
      });
    } catch (e) {
      debugPrint('AddNewCase: failed to fetch consumer forum states: $e');
      if (!mounted || token != _consumerStatesFetchToken) return;
      setState(() {
        _isLoadingConsumerStates = false;
        _consumerStatesError = e.toString();
      });
    }
  }

  Future<void> _fetchConsumerForumDistricts() async {
    final stateId = _selectedConsumerState;
    final token = ++_consumerDistrictsFetchToken;
    if (stateId == null) {
      if (mounted) {
        setState(() {
          _consumerDistricts = [];
          _selectedConsumerDistrict = null;
          _isLoadingConsumerDistricts = false;
          _consumerDistrictsError = null;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _isLoadingConsumerDistricts = true;
        _consumerDistrictsError = null;
      });
    }
    try {
      final rows = await SupabaseRefFetchService.fetchConsumerForumDistricts(
        stateId: stateId,
      );
      if (!mounted || token != _consumerDistrictsFetchToken) return;
      setState(() {
        _consumerDistricts = rows;
        _isLoadingConsumerDistricts = false;
        if (_selectedConsumerDistrict != null &&
            !rows.any(
              (e) => _refString(e, 'id') == _selectedConsumerDistrict,
            )) {
          _selectedConsumerDistrict = null;
        }
      });
    } catch (e) {
      debugPrint('AddNewCase: failed to fetch consumer forum districts: $e');
      if (!mounted || token != _consumerDistrictsFetchToken) return;
      setState(() {
        _isLoadingConsumerDistricts = false;
        _consumerDistrictsError = e.toString();
      });
    }
  }

  /// Fetches court complexes from Supabase `court_complex`,
  /// filtered server-side by [stateName] and [districtName].
  Future<void> _fetchCourtComplexes({
    String? stateName,
    String? districtName,
  }) async {
    stateName ??= _selectedState;
    if (districtName == null && _selectedDistrict != null) {
      final d = _districts.where((d) => d.id == _selectedDistrict).firstOrNull;
      districtName = d?.districtName;
    }
    if (stateName == null || districtName == null) {
      if (mounted) {
        setState(() {
          _courtComplexes = [];
          _isLoadingCourtComplexes = false;
          _courtComplexesError = null;
        });
      } else {
        _courtComplexes = [];
      }
      return;
    }

    final token = ++_courtComplexesFetchToken;
    if (mounted) {
      setState(() {
        _isLoadingCourtComplexes = true;
        _courtComplexesError = null;
      });
    }
    try {
      final rows = await SupabaseRefFetchService.fetchCourtComplexes(
        stateName: stateName,
        districtName: districtName,
      );
      if (!mounted || token != _courtComplexesFetchToken) return;
      setState(() {
        _courtComplexes = rows;
        _isLoadingCourtComplexes = false;
        if (_courtComplexes.length == 1) {
          _selectedCourtComplex = _refString(_courtComplexes.first, 'id');
        } else if (_selectedCourtComplex != null &&
            !_courtComplexes.any(
              (e) => _refString(e, 'id') == _selectedCourtComplex,
            )) {
          _selectedCourtComplex = null;
        }
        _clearInvalidCaseType();
      });
      if (_selectedCourtComplex != null) {
        _fetchCaseTypes();
      }
    } catch (e) {
      debugPrint('AddNewCase: failed to fetch court complexes: $e');
      if (!mounted || token != _courtComplexesFetchToken) return;
      setState(() {
        _isLoadingCourtComplexes = false;
        _courtComplexesError = e.toString();
        _clearInvalidCaseType();
      });
    }
  }

  Future<void> _loadProceedingsData() async {
    try {
      final db = AppDatabase.instance;
      final firmId = Globals.firmDetails?.id;

      // Load clients
      var clientsQuery = db.select(db.clients)
        ..where((t) => t.rowDeleted.equals(false));
      if (firmId != null) {
        clientsQuery = clientsQuery..where((t) => t.firmId.equals(firmId));
      }
      final clients = await clientsQuery.get();

      // Load advocates (users with hasEnrolementNo == true and terminated == false)
      var advocatesQuery = db.select(db.appUsers)
        ..where(
          (t) =>
              t.hasEnrolementNo.equals(true) &
              t.terminated.equals(false) &
              t.rowDeleted.equals(false),
        );
      if (firmId != null) {
        advocatesQuery = advocatesQuery..where((t) => t.firmId.equals(firmId));
      }
      final advocates = await advocatesQuery.get();

      setState(() {
        _clients = clients;
        _advocates = advocates;
        _isLoadingProceedingsData = false;
      });
    } catch (e) {
      debugPrint('Error loading proceedings data: $e');
      setState(() => _isLoadingProceedingsData = false);
    }
  }

  void _subscribeToDistricts() {
    _districtsSubscription?.cancel();
    final db = AppDatabase.instance;

    // Only subscribe if state is selected
    if (_selectedState != null) {
      var query = db.select(db.districts)
        ..where(
          (t) => t.state.equals(_selectedState!) & t.rowDeleted.equals(false),
        );

      _districtsSubscription = query.watch().listen(
        (districts) {
          if (mounted) {
            setState(() {
              _districts = districts;
            });
          }
        },
        onError: (e) {
          debugPrint('Error streaming districts: $e');
        },
      );
    } else {
      // Clear districts if no state selected
      if (mounted) {
        setState(() {
          _districts = [];
        });
      }
    }
  }

  void _subscribeToClients() {
    _clientsSubscription?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    var query = db.select(db.clients)
      ..where(
        (t) =>
            t.rowDeleted.equals(false) &
            (firmId != null ? t.firmId.equals(firmId) : t.firmId.isNull()),
      );

    _clientsSubscription = query.watch().listen(
      (clients) {
        if (mounted) {
          setState(() {
            _clients = clients;
          });
        }
      },
      onError: (e) {
        debugPrint('Error streaming clients: $e');
      },
    );
  }

  void _showAddClientDialog(BuildContext context) {
    if (AppBreakpoints.isCompact(context)) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        enableDrag: false,
        builder: (context) {
          return SizedBox(
            height: MediaQuery.of(context).size.height * 0.9,
            child: AddOrEditClient(
              onCreated: () {
                Navigator.pop(context);
                // Clients will be automatically reloaded via watch
              },
            ),
          );
        },
      );
    } else {
      showGeneralDialog(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Dismiss',
        barrierColor: Colors.black.withValues(alpha: 0.5),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (context, animation, secondaryAnimation) {
          return Align(
            alignment: Alignment.centerRight,
            child: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: 500,
                height: double.infinity,
                child: AddOrEditClient(
                  onCreated: () {
                    Navigator.pop(context);
                    // Clients will be automatically reloaded via watch
                  },
                ),
              ),
            ),
          );
        },
        transitionBuilder: (context, animation, secondaryAnimation, child) {
          return SlideTransition(
            position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
                .animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeInOutCubic,
                  ),
                ),
            child: child,
          );
        },
      );
    }
  }

  Future<void> _selectCaseFilingDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedCaseFilingDate ?? DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      initialEntryMode: DatePickerEntryMode.calendarOnly,
    );
    if (picked != null && picked != _selectedCaseFilingDate) {
      final bool hasHearingDates = _hearings.any(
        (hearing) => hearing['date'] != null,
      );
      if (hasHearingDates) {
        if (!mounted) return;
        final bool? confirmed = await ConfirmationDialog.show(
          context: context,
          title: 'Change Case Filing Date?',
          message:
              'Changing the Case Filing Date will reset all hearing dates. Do you want to continue?',
          confirmText: 'Change Date',
          cancelText: 'Cancel',
          isDestructive: true,
          icon: CupertinoIcons.calendar_badge_minus,
          onConfirm: () {},
        );
        if (!mounted) return;
        if (confirmed != true) return;
        setState(() {
          _selectedCaseFilingDate = picked;
          _caseFilingDateController.text = _formatDate(picked);
          for (var hearing in _hearings) {
            (hearing['summary'] as TextEditingController?)?.dispose();
            (hearing['dateController'] as TextEditingController?)?.dispose();
          }
          _hearings.clear();
        });
      } else {
        setState(() {
          _selectedCaseFilingDate = picked;
          _caseFilingDateController.text = _formatDate(picked);
        });
      }
    }
  }

  @override
  void dispose() {
    _districtsSubscription?.cancel();
    _clientsSubscription?.cancel();
    _caseFilingDateController.dispose();
    _decisionDateController.dispose();
    _respondentNameController.dispose();
    _respondentAddressController.dispose();
    _respondentContactController.dispose();
    _respondentAdvocateNameController.dispose();
    _applicantNameController.dispose();
    _applicantAddressController.dispose();
    _applicantContactController.dispose();
    _applicantAdvocateNameController.dispose();
    _policeStationController.dispose();
    _investigationOfficerController.dispose();
    _underSectionController.dispose();
    _firNumberController.dispose();
    _investigationOfficerContactController.dispose();
    // Dispose all hearing summary + date controllers
    for (var hearing in _hearings) {
      (hearing['summary'] as TextEditingController?)?.dispose();
      (hearing['dateController'] as TextEditingController?)?.dispose();
    }
    super.dispose();
  }

  bool _checkHasChanges() {
    // Check if any field has been modified from its initial (empty) state
    if (_selectedCourt != null) return true;
    if (_selectedHighCourt != null) return true;
    if (_selectedBench != null) return true;
    if (_selectedTribunal != null) return true;
    if (_selectedTribunalLocation != null) return true;
    if (_selectedTribunalBench != null) return true;
    if (_selectedTribunalSubBench != null) return true;
    if (_selectedConsumerState != null) return true;
    if (_selectedConsumerDistrict != null) return true;
    if (_selectedCaseFilingDate != null) return true;
    if (_selectedCaseType != null) return true;
    if (_caseNumberController.text.trim().isNotEmpty) return true;
    if (_diaryNoController.text.trim().isNotEmpty) return true;
    if (_cnrNumberController.text.trim().isNotEmpty) return true;
    if (_selectedState != null) return true;
    if (_selectedDistrict != null) return true;
    if (_selectedCourtComplex != null) return true;
    if (_courtNumberController.text.trim().isNotEmpty) return true;
    if (_judgeController.text.trim().isNotEmpty) return true;
    if (_selectedCaseStatus != null) return true;
    if (_selectedDecisionDate != null) return true;
    if (_selectedVerdict != null) return true;
    if (_selectedCourtProceeding != null) return true;
    if (_selectedApplicantClientId != null) return true;
    if (_selectedApplicantAdvocateId != null) return true;
    if (_selectedRespondentClientId != null) return true;
    if (_selectedRespondentAdvocateId != null) return true;
    if (_respondentNameController.text.trim().isNotEmpty) return true;
    if (_respondentAddressController.text.trim().isNotEmpty) return true;
    if (_respondentContactController.text.trim().isNotEmpty) return true;
    if (_respondentAdvocateNameController.text.trim().isNotEmpty) return true;
    if (_applicantNameController.text.trim().isNotEmpty) return true;
    if (_applicantAddressController.text.trim().isNotEmpty) return true;
    if (_applicantContactController.text.trim().isNotEmpty) return true;
    if (_applicantAdvocateNameController.text.trim().isNotEmpty) return true;
    if (_hearings.isNotEmpty) return true;

    return false;
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) {
      ToastService.show(
        'Please fill all required fields',
        type: ToastType.error,
      );
      return;
    }

    // Validate the platform-specific upload payload, not only its display name.
    final hasFinalOrderFile = kIsWeb
        ? _finalOrderFileBytes != null
        : _finalOrderFilePath != null;
    if (_selectedCaseStatus == 'Closed' &&
        (_finalOrderFileName == null || !hasFinalOrderFile)) {
      ToastService.show(
        'Please upload final order judgement file',
        type: ToastType.error,
      );
      return;
    }

    // Validate hearing fields
    for (var i = 0; i < _hearings.length; i++) {
      final hearing = _hearings[i];
      if (hearing['date'] == null) {
        ToastService.show(
          'Please select hearing date for Hearing ${i + 1}',
          type: ToastType.error,
        );
        return;
      }
      if (hearing['mode'] == null) {
        ToastService.show(
          'Please select hearing mode for Hearing ${i + 1}',
          type: ToastType.error,
        );
        return;
      }
    }

    if (!Globals.checkInternetWithToast()) return;

    // Lock the Save button BEFORE the awaited checks below. They make server
    // calls (plan + case count); with the lock set afterwards a second tap
    // during that wait ran a second save and created a duplicate case.
    if (_isSaving || !mounted) return;
    setState(() => _isSaving = true);

    try {
      if (!await SubscriptionGuard.ensureCanAddCase()) return;
      final newFileBytes = kIsWeb
          ? (_finalOrderFileBytes?.lengthInBytes ?? 0)
          : (_finalOrderFilePath != null
                ? await File(_finalOrderFilePath!).length()
                : 0);
      if (!await SubscriptionGuard.ensureStorageFor(newFileBytes)) return;

      if (!mounted) return;

      final firmId = Globals.firmDetails?.id;
      if (firmId == null) {
        throw Exception('Firm ID not found');
      }

      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      // Generate a unique ID for the case
      final caseId = const Uuid().v4();

      // Resolve readable names for selected IDs
      final highCourtName = _selectedHighCourt != null
          ? _highCourts
                .where((hc) => _refString(hc, 'id') == _selectedHighCourt)
                .map((hc) => _refString(hc, 'high_court_name'))
                .firstOrNull
          : null;
      final benchName = _selectedBench != null
          ? _benches
                .where((b) => _refString(b, 'id') == _selectedBench)
                .map((b) => _refString(b, 'bench_name'))
                .firstOrNull
          : null;
      final tribunalName = _selectedTribunal != null
          ? _tribunals
                .where((t) => _refString(t, 'id') == _selectedTribunal)
                .map((t) => _refString(t, 'tribunal_name'))
                .firstOrNull
          : null;
      final tribunalLocationName = _selectedTribunalLocation != null
          ? _tribunalLocations
                .where((l) => _refString(l, 'id') == _selectedTribunalLocation)
                .map((l) => _refString(l, 'location_name'))
                .firstOrNull
          : null;
      final tribunalBenchName = _selectedTribunalBench != null
          ? _tribunalBenches
                .where((b) => _refString(b, 'id') == _selectedTribunalBench)
                .map((b) => _refString(b, 'bench_name'))
                .firstOrNull
          : null;
      final tribunalSubBenchName = _selectedTribunalSubBench != null
          ? _tribunalSubBenches
                .where((b) => _refString(b, 'id') == _selectedTribunalSubBench)
                .map((b) => _refString(b, 'bench_name'))
                .firstOrNull
          : null;
      final consumerStateName = _selectedConsumerState != null
          ? _consumerStates
                .where((s) => _refString(s, 'id') == _selectedConsumerState)
                .map((s) => _refString(s, 'state_name'))
                .firstOrNull
          : null;
      final consumerDistrictName = _selectedConsumerDistrict != null
          ? _consumerDistricts
                .where((d) => _refString(d, 'id') == _selectedConsumerDistrict)
                .map((d) => _refString(d, 'district_name'))
                .firstOrNull
          : null;
      final districtName = _selectedDistrict != null
          ? _districts
                .where((d) => d.id == _selectedDistrict)
                .map((d) => d.districtName)
                .firstOrNull
          : null;
      final courtComplexName = _selectedCourtComplex != null
          ? _courtComplexes
                .where((c) => _refString(c, 'id') == _selectedCourtComplex)
                .map((c) => _refString(c, 'court_complex_name'))
                .firstOrNull
          : null;
      final caseTypeName = _selectedCaseType != null
          ? (_visibleCaseTypes
                    .where((c) => _refString(c, 'id') == _selectedCaseType)
                    .map((c) => _refString(c, 'case_type_name'))
                    .firstOrNull ??
                _caseTypes
                    .where((c) => _refString(c, 'id') == _selectedCaseType)
                    .map((c) => _refString(c, 'case_type_name'))
                    .firstOrNull)
          : null;

      // Prepare case data
      final caseData = <String, dynamic>{
        'id': caseId,
        'court': _selectedCourt,
        'high_court': highCourtName,
        // Consumer Forum saves its state in `bench` and district in
        // `sub_bench` (from consumer_forum_state / consumer_forum_district).
        'bench': benchName ?? tribunalBenchName ?? consumerStateName,
        'tribunal': tribunalName,
        'sub_bench': tribunalSubBenchName ?? consumerDistrictName,
        'tribunal_location': tribunalLocationName,
        'state': _selectedCourt == 'District Court' ? _selectedState : null,
        'district': _selectedCourt == 'District Court' ? districtName : null,
        'court_complex': _selectedCourt == 'District Court'
            ? courtComplexName
            : null,
        'case_filling_date': _selectedCaseFilingDate?.toUtc().toIso8601String(),
        'case_number': _caseNumberController.text.trim(),
        'case_type': caseTypeName,
        'cnr_number': _cnrNumberController.text.trim(),
        'court_proceeding': _selectedCourtProceeding,
        'case_status': _selectedCaseStatus,
        'decision_date': _selectedDecisionDate?.toUtc().toIso8601String(),
        'verdict': _selectedVerdict,
        'firm_id': firmId,
        'applicant_advocate_id': _selectedCourtProceeding == 'Applicant'
            ? _selectedApplicantAdvocateId
            : null,
        'applicant_advocate_name': _selectedCourtProceeding == 'Respondent'
            ? _applicantAdvocateNameController.text.trim()
            : null,
        'respondent_advocate_id': _selectedCourtProceeding == 'Respondent'
            ? _selectedRespondentAdvocateId
            : null,
        'respondent_advocate_name': _selectedCourtProceeding == 'Applicant'
            ? _respondentAdvocateNameController.text.trim()
            : null,
        'applicant_advocate_logs': jsonEncode([
          {
            'date': DateTime.now().toUtc().toIso8601String(),
            'advocate': _selectedCourtProceeding == 'Applicant'
                ? _selectedApplicantAdvocateId
                : _applicantAdvocateNameController.text.trim(),
          },
        ]),
        'respondent_advocate_logs': jsonEncode([
          {
            'date': DateTime.now().toUtc().toIso8601String(),
            'advocate': _selectedCourtProceeding == 'Respondent'
                ? _selectedRespondentAdvocateId
                : _respondentAdvocateNameController.text.trim(),
          },
        ]),
        'court_number': _courtNumberController.text.trim(),
        'judge': _judgeController.text.trim(),
        'case_filling_type': null,
        'diary_no': _diaryNoController.text.trim(),
        'applicant_client_id': _selectedCourtProceeding == 'Applicant'
            ? _selectedApplicantClientId
            : null,
        'respondent_client_id': _selectedCourtProceeding == 'Respondent'
            ? _selectedRespondentClientId
            : null,
        'applicant_name': _selectedCourtProceeding == 'Respondent'
            ? _applicantNameController.text.trim()
            : null,
        'respondent_name': _selectedCourtProceeding == 'Applicant'
            ? _respondentNameController.text.trim()
            : null,
        'applicant_address': _selectedCourtProceeding == 'Respondent'
            ? _applicantAddressController.text.trim()
            : null,
        'respondent_address': _selectedCourtProceeding == 'Applicant'
            ? _respondentAddressController.text.trim()
            : null,
        'applicant_contact_number':
            _selectedCourtProceeding == 'Respondent' &&
                _applicantContactController.text.trim().isNotEmpty
            ? _applicantContactController.text.trim()
            : null,
        'respondent_contact_number':
            _selectedCourtProceeding == 'Applicant' &&
                _respondentContactController.text.trim().isNotEmpty
            ? _respondentContactController.text.trim()
            : null,
        'police_station': _policeStationController.text.trim().isEmpty
            ? null
            : _policeStationController.text.trim(),
        'investigation_officer':
            _investigationOfficerController.text.trim().isEmpty
            ? null
            : _investigationOfficerController.text.trim(),
        'under_section': _underSectionController.text.trim().isEmpty
            ? null
            : _underSectionController.text.trim(),
        'fir_number': _firNumberController.text.trim().isEmpty
            ? null
            : _firNumberController.text.trim(),
        'investigation_officer_contact_number':
            _investigationOfficerContactController.text.trim().isEmpty
            ? null
            : _investigationOfficerContactController.text.trim(),
        'final_order_judgement_file': null, // Will be set by file upload
      };

      // Prepare file uploads
      final files = <FileUploadInfo>[];
      String? publicUrl;

      if (kIsWeb) {
        if (_finalOrderFileBytes != null) {
          publicUrl = await _uploadFileWeb(
            'finalOrderJudgement/$caseId.pdf',
            _finalOrderFileBytes!,
          );
          if (publicUrl != null) {
            caseData['final_order_judgement_file'] = publicUrl;
            caseData['final_order_judgement_file_size'] = _finalOrderFileBytes!
                .lengthInBytes
                .toDouble();
          }
        }
      } else {
        if (_finalOrderFilePath != null) {
          files.add(
            FileUploadInfo(
              fieldName: 'final_order_judgement_file',
              storagePath:
                  'finalOrderJudgement/$caseId${p.extension(_finalOrderFilePath!)}',
              file: File(_finalOrderFilePath!),
              fileExtension: p
                  .extension(_finalOrderFilePath!)
                  .replaceFirst('.', ''),
            ),
          );
        }
      }

      // Permission Check
      final permission = await userPermission('cases');

      if (!mounted) return;

      SyncOp caseOp;
      bool needsApproval = false;

      if (isAdmin) {
        // Admin can directly insert
        caseOp = SyncOp(
          tableName: 'cases',
          type: SyncType.insert,
          description: 'Created new case: ${_caseNumberController.text.trim()}',
          data: caseData,
          files: files.isNotEmpty ? files : null,
        );
      } else {
        final bool canCreate = permission.hasCanCreate;
        final bool createNeedsApproval = permission.hasCreateNeedsApproval;

        if (canCreate && createNeedsApproval) {
          // Send for approval
          needsApproval = true;
          final approvalId = const Uuid().v4();

          // Prepare hearing data for approval
          final hearingsData = _hearings.map((hearing) {
            return {
              'id': const Uuid().v4(),
              'case_id': caseId,
              'firm_id': firmId,
              'date': (hearing['date'] as DateTime?)?.toUtc().toIso8601String(),
              'summary':
                  (hearing['summary'] as TextEditingController?)?.text.trim() ??
                  '',
              'hearing_mode': hearing['mode'],
            };
          }).toList();

          // Add hearings to case data for approval
          final approvalData = Map<String, dynamic>.from(caseData);
          approvalData['hearings'] = hearingsData;

          // Prepare file uploads for approval
          final approvalFiles = <FileUploadInfo>[];
          if (kIsWeb) {
            if (publicUrl != null) {
              approvalData['final_order_judgement_file'] = publicUrl;
              approvalData['final_order_judgement_file_size'] =
                  _finalOrderFileBytes!.lengthInBytes.toDouble();
            }
          } else {
            if (_finalOrderFilePath != null) {
              final file = File(_finalOrderFilePath!);
              final storagePath =
                  'finalOrderJudgement/$caseId${p.extension(_finalOrderFilePath!)}';
              approvalFiles.add(
                FileUploadInfo(
                  fieldName: 'final_order_judgement_file',
                  storagePath: storagePath,
                  file: file,
                  fileExtension: p
                      .extension(_finalOrderFilePath!)
                      .replaceFirst('.', ''),
                ),
              );
              // Add the expected public URL to approval data
              final url = SupabaseStorageService.getObjectUrl(storagePath);
              approvalData['final_order_judgement_file'] = url;
              approvalData['final_order_judgement_file_size'] = file
                  .lengthSync()
                  .toDouble();
            }
          }

          caseOp = SyncOp(
            tableName: 'global_approval',
            type: SyncType.insert,
            description:
                'Sent new case registration request for approval: ${_caseNumberController.text.trim()}',
            data: {
              'id': approvalId,
              'description':
                  'New Case Registration Request: ${_caseNumberController.text.trim()}',
              'approval_type': 'Insert',
              'status': 'Pending',
              'action_by': user!.id,
              'firm_id': firmId,
              'table_name': 'cases',
              'new_data': jsonEncode(approvalData),
            },
            files: approvalFiles.isNotEmpty ? approvalFiles : null,
          );
        } else if (canCreate && !createNeedsApproval) {
          // Direct insert
          caseOp = SyncOp(
            tableName: 'cases',
            type: SyncType.insert,
            description:
                'Created new case: ${_caseNumberController.text.trim()}',
            data: caseData,
            files: files.isNotEmpty ? files : null,
          );
        } else {
          throw Exception('You do not have permission to create cases');
        }
      }

      // Prepare hearing ops
      final List<SyncOp> hearingOps = [];
      if (!needsApproval) {
        // Only prepare hearing ops for direct insert (not for approval flow)
        for (final hearing in _hearings) {
          final hearingData = {
            'id': const Uuid().v4(),
            'case_id': caseId,
            'firm_id': firmId,
            'date': (hearing['date'] as DateTime?)?.toUtc().toIso8601String(),
            'summary':
                (hearing['summary'] as TextEditingController?)?.text.trim() ??
                '',
            'hearing_mode': hearing['mode'],
          };

          hearingOps.add(
            SyncOp(
              tableName: 'hearing_date',
              type: SyncType.insert,
              description:
                  'Added hearing for case: ${_caseNumberController.text.trim()}',
              data: hearingData,
            ),
          );
        }
      }

      // If approval needed, add notification
      if (needsApproval) {
        final recipientIds = await getApprovalRecipients('case');
        if (recipientIds.isNotEmpty) {
          final notificationOp = SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            description: 'Created approval notification for case',
            data: {
              'id': const Uuid().v4(),
              'title': 'New Case Registration Request',
              'text':
                  'A new registration request for "${_caseNumberController.text.trim()}" has been initiated by ${user?.name ?? 'Employee'}.',
              'route_page': 'global_approval_phone',
              'send_to': jsonEncode(recipientIds),
            },
          );

          if (mounted) {
            await LocalToCloud.syncData(
              context: context,
              ops: [caseOp, notificationOp],
              onPop: () {
                ToastService.show(
                  'Approval request sent successfully',
                  type: ToastType.success,
                );
                widget.onCreated?.call();
              },
            );
          }
          return;
        }
      }

      // Execute sync (case + hearings)
      if (!mounted) return;
      final allOps = [caseOp, ...hearingOps];

      await LocalToCloud.syncData(
        context: context,
        ops: allOps,
        onPop: () {
          ToastService.show(
            needsApproval
                ? 'Approval request sent successfully'
                : 'Case created successfully',
            type: ToastType.success,
          );
          widget.onCreated?.call();
        },
      );
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to save case: $e', type: ToastType.error);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Widget _buildHighCourtDropdown(ColorScheme colorScheme) {
    return CustomDropdown<String>(
      // Stable key: changing the key would dispose/recreate the dropdown
      // state (focus nodes, overlay, search) on every list update.
      key: const ValueKey('high_court_dropdown'),
      value: _selectedHighCourt,
      title: 'High Court',
      isLoading: _isLoadingHighCourts,
      hintText: _highCourtsError != null
          ? 'Load failed — tap here to retry'
          : _isLoadingHighCourts
          ? 'Loading high courts…'
          : _highCourts.isEmpty
          ? 'No high courts available'
          : 'Select High Court',
      isRequired: true,
      showSearch: true,
      searchHintText: 'Search high court...',
      items: _highCourts.map((hc) {
        return DropdownMenuItem<String>(
          value: _refString(hc, 'id'),
          child: Text(_refString(hc, 'high_court_name') ?? ''),
        );
      }).toList(),
      onChanged: _isLoadingHighCourts || _highCourtsError != null
          ? (value) {
              // Retry the Supabase fetch on a failed load.
              _fetchHighCourts();
            }
          : (value) {
              setState(() {
                _selectedHighCourt = value;
                _selectedBench = null;
                _benches = [];
                _clearInvalidCaseType();
              });
              _fetchBenches();
              // Re-fetch case types so the list is fresh before it is
              // filtered by this High Court / its benches.
              _fetchCaseTypes();
            },
    );
  }

  Widget _buildBenchDropdown(ColorScheme colorScheme) {
    return CustomDropdown<String>(
      key: const ValueKey('bench_dropdown'),
      value: _selectedBench,
      title: 'Bench',
      isLoading: _isLoadingBenches,
      hintText: _benchesError != null
          ? 'Load failed — tap here to retry'
          : _isLoadingBenches
          ? 'Loading benches…'
          : 'Select Bench',
      isRequired: true,
      showSearch: true,
      searchHintText: 'Search bench...',
      items: _benches.map((bench) {
        return DropdownMenuItem<String>(
          value: _refString(bench, 'id'),
          child: Text(_refString(bench, 'bench_name') ?? ''),
        );
      }).toList(),
      onChanged: _isLoadingBenches || _benchesError != null
          ? (value) {
              // Retry the Supabase fetch on a failed load.
              _fetchBenches();
            }
          : (value) {
              setState(() {
                _selectedBench = value;
                _clearInvalidCaseType();
              });
              // Re-fetch case types so the list is fresh before it is
              // filtered by the selected bench.
              _fetchCaseTypes();
            },
    );
  }

  Widget _buildTribunalDropdown(ColorScheme colorScheme) {
    return CustomDropdown<String>(
      key: const ValueKey('tribunal_dropdown'),
      value: _selectedTribunal,
      title: 'Tribunal',
      isLoading: _isLoadingTribunals,
      hintText: _tribunalsError != null
          ? 'Load failed — tap here to retry'
          : _isLoadingTribunals
          ? 'Loading tribunals…'
          : _tribunals.isEmpty
          ? 'No tribunals available'
          : 'Select Tribunal',
      isRequired: true,
      showSearch: true,
      searchHintText: 'Search tribunal...',
      items: _tribunals.map((t) {
        return DropdownMenuItem<String>(
          value: _refString(t, 'id'),
          child: Text(_refString(t, 'tribunal_name') ?? ''),
        );
      }).toList(),
      onChanged: _isLoadingTribunals || _tribunalsError != null
          ? (value) {
              _fetchTribunals();
            }
          : (value) {
              setState(() {
                _selectedTribunal = value;
                _selectedTribunalBench = null;
                _tribunalBenches = [];
                _selectedTribunalSubBench = null;
                _tribunalSubBenches = [];
                _selectedTribunalLocation = null;
                _tribunalLocations = [];
                _clearInvalidCaseType();
              });
              _fetchTribunalLocations();
              _fetchTribunalBenches();
              _fetchCaseTypes();
            },
    );
  }

  Widget _buildTribunalLocationDropdown(ColorScheme colorScheme) {
    final title = _tribunalLocationTitle;
    return CustomDropdown<String>(
      key: ValueKey('tribunal_location_dropdown_${_selectedTribunal}_$title'),
      value: _selectedTribunalLocation,
      title: title,
      isLoading: _isLoadingTribunalLocations,
      hintText: _tribunalLocationsError != null
          ? 'Load failed — tap here to retry'
          : _isLoadingTribunalLocations
          ? 'Loading ${title.toLowerCase()}…'
          : 'Select $title',
      isRequired: true,
      showSearch: true,
      searchHintText: 'Search ${title.toLowerCase()}...',
      items: _tribunalLocations.map((location) {
        return DropdownMenuItem<String>(
          value: _refString(location, 'id'),
          child: Text(_refString(location, 'location_name') ?? ''),
        );
      }).toList(),
      onChanged: _isLoadingTribunalLocations || _tribunalLocationsError != null
          ? (value) {
              _fetchTribunalLocations();
            }
          : (value) {
              setState(() {
                _selectedTribunalLocation = value;
                _clearInvalidCaseType();
              });
              _fetchCaseTypes();
            },
    );
  }

  Widget _buildTribunalBenchDropdown(
    ColorScheme colorScheme, {
    String? titleOverride,
  }) {
    final title = titleOverride ?? _tribunalBenchKind;
    return CustomDropdown<String>(
      key: ValueKey('tribunal_bench_dropdown_${_selectedTribunal}_$title'),
      value: _selectedTribunalBench,
      title: title,
      isLoading: _isLoadingTribunalBenches,
      hintText: _tribunalBenchesError != null
          ? 'Load failed — tap here to retry'
          : _isLoadingTribunalBenches
          ? 'Loading ${title.toLowerCase()}…'
          : 'Select $title',
      isRequired: true,
      showSearch: true,
      searchHintText: 'Search ${title.toLowerCase()}...',
      items: _tribunalBenches.map((bench) {
        return DropdownMenuItem<String>(
          value: _refString(bench, 'id'),
          child: Text(_refString(bench, 'bench_name') ?? ''),
        );
      }).toList(),
      onChanged: _isLoadingTribunalBenches || _tribunalBenchesError != null
          ? (value) {
              _fetchTribunalBenches();
            }
          : (value) {
              setState(() {
                _selectedTribunalBench = value;
                _selectedTribunalSubBench = null;
                _tribunalSubBenches = [];
                _clearInvalidCaseType();
              });
              _fetchTribunalSubBenches();
              _fetchCaseTypes();
            },
    );
  }

  Widget _buildTribunalSubBenchDropdown(
    ColorScheme colorScheme, {
    String? titleOverride,
  }) {
    final title = titleOverride ?? _tribunalSubBenchKind;
    return CustomDropdown<String>(
      key: ValueKey(
        'tribunal_sub_bench_dropdown_${_selectedTribunalBench}_$title',
      ),
      value: _selectedTribunalSubBench,
      title: title,
      isLoading: _isLoadingTribunalSubBenches,
      hintText: _tribunalSubBenchesError != null
          ? 'Load failed — tap here to retry'
          : _isLoadingTribunalSubBenches
          ? 'Loading ${title.toLowerCase()}…'
          : 'Select $title',
      isRequired: true,
      showSearch: true,
      searchHintText: 'Search ${title.toLowerCase()}...',
      items: _tribunalSubBenches.map((bench) {
        return DropdownMenuItem<String>(
          value: _refString(bench, 'id'),
          child: Text(_refString(bench, 'bench_name') ?? ''),
        );
      }).toList(),
      onChanged:
          _isLoadingTribunalSubBenches || _tribunalSubBenchesError != null
          ? (value) {
              _fetchTribunalSubBenches();
            }
          : (value) {
              setState(() {
                _selectedTribunalSubBench = value;
                _clearInvalidCaseType();
              });
              _fetchCaseTypes();
            },
    );
  }

  Widget _buildConsumerForumLevelDropdown(ColorScheme colorScheme) {
    return CustomDropdown<String>(
      key: const ValueKey('consumer_forum_level_dropdown'),
      value: _selectedConsumerForumLevel,
      title: 'Forum Level',
      hintText: 'Select Forum Level',
      isRequired: true,
      items: const [
        DropdownMenuItem(value: 'District', child: Text('District')),
        DropdownMenuItem(value: 'State', child: Text('State')),
        DropdownMenuItem(value: 'National', child: Text('National')),
      ],
      onChanged: _onConsumerForumLevelChanged,
    );
  }

  /// Picks the consumer tribunal for the level (DCDRC / SCDRC; NCDRC is
  /// chosen by the user in the National Forum dropdown) and loads its
  /// benches. State / district forums then reuse the tribunal bench and
  /// sub-bench dropdowns.
  Future<void> _onConsumerForumLevelChanged(String? level) async {
    setState(() {
      _selectedConsumerForumLevel = level;
      _selectedTribunal = null;
      _selectedTribunalBench = null;
      _tribunalBenches = [];
      _selectedTribunalSubBench = null;
      _tribunalSubBenches = [];
      _selectedTribunalLocation = null;
      _tribunalLocations = [];
      _clearConsumerStateAndDistrict();
      _clearInvalidCaseType();
    });
    if (level != null && level != 'National') {
      if (_tribunals.isEmpty) await _fetchTribunals();
      if (!mounted || _selectedConsumerForumLevel != level) return;
      final prefix = _consumerForumTribunalPrefix[level]!;
      final tribunalId = _tribunals
          .where(
            (t) => (_refString(t, 'tribunal_name') ?? '').startsWith(prefix),
          )
          .map((t) => _refString(t, 'id'))
          .firstOrNull;
      if (tribunalId == null) return;
      setState(() => _selectedTribunal = tribunalId);
      // State / District levels pick from the e-Jagriti state & district
      // lists rather than tribunal benches.
      _fetchConsumerForumStates();
    }
    _fetchCaseTypes();
  }

  Widget _buildConsumerStateDropdown(ColorScheme colorScheme) {
    return CustomDropdown<String>(
      key: const ValueKey('consumer_state_dropdown'),
      value: _selectedConsumerState,
      title: 'State',
      isLoading: _isLoadingConsumerStates,
      hintText: _consumerStatesError != null
          ? 'Load failed — tap here to retry'
          : _isLoadingConsumerStates
          ? 'Loading states…'
          : 'Select State',
      isRequired: true,
      showSearch: true,
      searchHintText: 'Search state...',
      items: _consumerStates.map((s) {
        return DropdownMenuItem<String>(
          value: _refString(s, 'id'),
          child: Text(_refString(s, 'state_name') ?? ''),
        );
      }).toList(),
      onChanged: _isLoadingConsumerStates || _consumerStatesError != null
          ? (value) {
              _fetchConsumerForumStates();
            }
          : (value) {
              setState(() {
                _selectedConsumerState = value;
                _selectedConsumerDistrict = null;
                _consumerDistricts = [];
                _clearInvalidCaseType();
              });
              if (_selectedConsumerForumLevel == 'District') {
                _fetchConsumerForumDistricts();
              }
              _fetchCaseTypes();
            },
    );
  }

  Widget _buildConsumerDistrictDropdown(ColorScheme colorScheme) {
    return CustomDropdown<String>(
      key: ValueKey('consumer_district_dropdown_$_selectedConsumerState'),
      value: _selectedConsumerDistrict,
      title: 'District',
      isLoading: _isLoadingConsumerDistricts,
      hintText: _consumerDistrictsError != null
          ? 'Load failed — tap here to retry'
          : _isLoadingConsumerDistricts
          ? 'Loading districts…'
          : 'Select District',
      isRequired: true,
      showSearch: true,
      searchHintText: 'Search district...',
      items: _consumerDistricts.map((d) {
        return DropdownMenuItem<String>(
          value: _refString(d, 'id'),
          child: Text(_refString(d, 'district_name') ?? ''),
        );
      }).toList(),
      onChanged: _isLoadingConsumerDistricts || _consumerDistrictsError != null
          ? (value) {
              _fetchConsumerForumDistricts();
            }
          : (value) {
              setState(() {
                _selectedConsumerDistrict = value;
                _clearInvalidCaseType();
              });
              _fetchCaseTypes();
            },
    );
  }

  Widget _buildNationalForumDropdown(ColorScheme colorScheme) {
    final prefix = _consumerForumTribunalPrefix['National']!;
    final forums = _tribunals
        .where((t) => (_refString(t, 'tribunal_name') ?? '').startsWith(prefix))
        .toList();
    return CustomDropdown<String>(
      key: const ValueKey('consumer_national_forum_dropdown'),
      value: _selectedTribunal,
      title: 'National Forum',
      isLoading: _isLoadingTribunals,
      hintText: _tribunalsError != null
          ? 'Load failed — tap here to retry'
          : _isLoadingTribunals
          ? 'Loading national forum…'
          : 'Select National Forum',
      isRequired: true,
      items: forums.map((t) {
        return DropdownMenuItem<String>(
          value: _refString(t, 'id'),
          child: Text(_refString(t, 'tribunal_name') ?? ''),
        );
      }).toList(),
      onChanged: _isLoadingTribunals || _tribunalsError != null
          ? (value) {
              _fetchTribunals();
            }
          : (value) {
              setState(() {
                _selectedTribunal = value;
                _clearInvalidCaseType();
              });
              _fetchCaseTypes();
            },
    );
  }

  Widget _buildStateDropdown(ColorScheme colorScheme) {
    return CustomDropdown<String>(
      key: const ValueKey('state_dropdown'),
      value: _selectedState,
      title: 'State',
      hintText: 'Select State',
      isRequired: true,
      showSearch: true,
      searchHintText: 'Search state...',
      items: indianStates.map((state) {
        return DropdownMenuItem<String>(value: state, child: Text(state));
      }).toList(),
      onChanged: (val) {
        setState(() {
          _selectedState = val;
          _selectedDistrict = null;
          _selectedCourtComplex = null;
          _courtComplexes = [];
          _clearInvalidCaseType();
          if (val != null) {
            _subscribeToDistricts();
          } else {
            _districtsSubscription?.cancel();
            _districts = [];
          }
        });
        _fetchCaseTypes();
      },
    );
  }

  Widget _buildDistrictDropdown(ColorScheme colorScheme) {
    return GestureDetector(
      onTap: _selectedState == null
          ? () {
              ToastService.show(
                'Please select state in order to select district',
                type: ToastType.error,
              );
            }
          : null,
      child: AbsorbPointer(
        absorbing: _selectedState == null,
        child: CustomDropdown<String>(
          // Stable per-state key: value/items sync via didUpdateWidget, so
          // there is no need to dispose the dropdown on every version bump.
          key: ValueKey('district_dropdown_$_selectedState'),
          value: _selectedDistrict,
          title: 'District',
          isRequired: true,
          hintText: _selectedState == null
              ? 'Select State First'
              : (_districts.isEmpty
                    ? 'No districts available'
                    : 'Select District'),
          showSearch: true,
          searchHintText: 'Search district...',
          items: _districts.map((district) {
            return DropdownMenuItem<String>(
              value: district.id,
              child: Text(district.districtName ?? ''),
            );
          }).toList(),
          onChanged: _selectedState == null
              ? null
              : (value) {
                  setState(() {
                    _selectedDistrict = value;
                    _selectedCourtComplex = null;
                    _courtComplexes = [];
                    _clearInvalidCaseType();
                    if (value != null) {
                      final districtRow = _districts
                          .where((d) => d.id == value)
                          .firstOrNull;
                      _fetchCourtComplexes(
                        stateName: _selectedState,
                        districtName: districtRow?.districtName,
                      );
                    }
                  });
                  _fetchCaseTypes();
                },
        ),
      ),
    );
  }

  Widget _buildCourtComplexDropdown(ColorScheme colorScheme) {
    return GestureDetector(
      onTap: _selectedDistrict == null
          ? () {
              ToastService.show(
                'Please select district in order to select court complex',
                type: ToastType.error,
              );
            }
          : null,
      child: AbsorbPointer(
        absorbing: _selectedDistrict == null,
        child: CustomDropdown<String>(
          key: ValueKey('court_complex_dropdown_$_selectedDistrict'),
          value: _selectedCourtComplex,
          title: 'Court Complex',
          isRequired: true,
          isLoading: _isLoadingCourtComplexes,
          hintText: _selectedDistrict == null
              ? 'Select District First'
              : _courtComplexesError != null
              ? 'Load failed — tap here to retry'
              : _isLoadingCourtComplexes
              ? 'Loading court complexes…'
              : _courtComplexes.isEmpty
              ? 'No court complexes available'
              : 'Select Court Complex',
          showSearch: true,
          searchHintText: 'Search court complex...',
          items: _courtComplexes.map((courtComplex) {
            return DropdownMenuItem<String>(
              value: _refString(courtComplex, 'id'),
              child: Text(_refString(courtComplex, 'court_complex_name') ?? ''),
            );
          }).toList(),
          onChanged: _selectedDistrict == null
              ? null
              : _isLoadingCourtComplexes || _courtComplexesError != null
              ? (value) {
                  _fetchCourtComplexes();
                }
              : (value) {
                  setState(() {
                    _selectedCourtComplex = value;
                    _clearInvalidCaseType();
                  });
                  _fetchCaseTypes();
                },
        ),
      ),
    );
  }

  Widget _buildHearingMiniCard({
    required BuildContext context,
    required Map<String, dynamic> hearing,
    required int index,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    // Reuse the hearing's persistent date controller instead of allocating a
    // new TextEditingController on every build (leak + detach/attach churn).
    var dateController = hearing['dateController'] as TextEditingController?;
    if (dateController == null) {
      dateController = TextEditingController(
        text: _formatDate(hearing['date'] as DateTime?),
      );
      hearing['dateController'] = dateController;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.event_note,
                    color: colorScheme.secondary,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Hearing ${index + 1}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
              IconButton(
                onPressed: () => _removeHearing(hearing['id']),
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: colorScheme.error,
                  size: 20,
                ),
                tooltip: 'Remove hearing',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.8), height: 1),
          const SizedBox(height: 12),
          CustomTextField(
            controller: dateController,
            title: 'Hearing Date',
            hintText: 'Select hearing date',
            readOnly: true,
            showTrailingIcon: true,
            trailingIcon: CupertinoIcons.calendar,
            isRequired: true,
            onTap: () => _selectHearingDate(index),
          ),
          const SizedBox(height: 12),
          CustomDropdown<String>(
            value: hearing['mode'],
            title: 'Hearing Mode',
            hintText: 'Select hearing mode',
            isRequired: true,
            items: const [
              DropdownMenuItem(value: 'Virtual', child: Text('Virtual')),
              DropdownMenuItem(value: 'Onsite', child: Text('Onsite')),
            ],
            onChanged: (val) {
              setState(() {
                hearing['mode'] = val;
              });
            },
          ),
          const SizedBox(height: 12),
          CustomTextField(
            controller: hearing['summary'],
            title: 'Summary',
            hintText: 'Enter hearing summary',

            maxLines: 3,
          ),
        ],
      ),
    );
  }

  Widget _buildProceedingsNestedCard({
    Key? key,
    required BuildContext context,
    required String title,
    required IconData icon,
    required Color iconColor,
    required bool isClientSide,
    bool isRespondentMode = false,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    // Filter advocates based on can_view_all permission
    final currentUserId = Globals.userDetails?.userId;
    final filteredAdvocates = _canViewAllAdvocates
        ? _advocates
        : _advocates
              .where((advocate) => advocate.userId == currentUserId)
              .toList();

    return Container(
      key: key,
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: iconColor, size: 18),
              const SizedBox(width: 8),
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.8), height: 1),
          const SizedBox(height: 12),
          if (isClientSide && !isRespondentMode) ...[
            // Applicant: Client dropdown + Advocate dropdown
            CustomDropdown<String>(
              value: _selectedApplicantClientId,
              title: 'Select Applicant Client',
              hintText: 'Select client',
              isRequired: true,
              items: _clients.map((client) {
                return DropdownMenuItem<String>(
                  value: client.id,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        client.org ? Icons.business : Icons.person,
                        size: 18,
                        color: Theme.of(
                          context,
                        ).colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                      const SizedBox(width: 8),
                      Text(client.name ?? ''),
                    ],
                  ),
                );
              }).toList(),
              showAddButton: _canCreateClient,
              addButtonText: 'Add New Client',
              addButtonIcon: Icons.person_add_rounded,
              onAddPressed: _canCreateClient
                  ? () => _showAddClientDialog(context)
                  : null,
              onChanged: (val) {
                setState(() => _selectedApplicantClientId = val);
              },
            ),
            const SizedBox(height: 16),
            CustomDropdown<String>(
              value: _selectedApplicantAdvocateId,
              title: 'Select Advocate',
              hintText: 'Select advocate',
              isRequired: true,
              items: filteredAdvocates.map((advocate) {
                return DropdownMenuItem<String>(
                  value: advocate.id,
                  child: Text(advocate.name ?? ''),
                );
              }).toList(),
              onChanged: (val) {
                setState(() => _selectedApplicantAdvocateId = val);
              },
            ),
          ] else if (isClientSide && isRespondentMode) ...[
            // Respondent: Client dropdown + Advocate dropdown
            CustomDropdown<String>(
              value: _selectedRespondentClientId,
              title: 'Select Respondent Client',
              hintText: 'Select client',
              isRequired: true,
              items: _clients.map((client) {
                return DropdownMenuItem<String>(
                  value: client.id,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        client.org ? Icons.business : Icons.person,
                        size: 18,
                        color: Theme.of(
                          context,
                        ).colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                      const SizedBox(width: 8),
                      Text(client.name ?? ''),
                    ],
                  ),
                );
              }).toList(),
              showAddButton: _canCreateClient,
              addButtonText: 'Add New Client',
              addButtonIcon: Icons.person_add_rounded,
              onAddPressed: _canCreateClient
                  ? () => _showAddClientDialog(context)
                  : null,
              onChanged: (val) {
                setState(() => _selectedRespondentClientId = val);
              },
            ),
            const SizedBox(height: 16),
            CustomDropdown<String>(
              value: _selectedRespondentAdvocateId,
              title: 'Select Advocate',
              hintText: 'Select advocate',
              isRequired: true,
              items: filteredAdvocates.map((advocate) {
                return DropdownMenuItem<String>(
                  value: advocate.id,
                  child: Text(advocate.name ?? ''),
                );
              }).toList(),
              onChanged: (val) {
                setState(() => _selectedRespondentAdvocateId = val);
              },
            ),
          ] else if (!isClientSide && !isRespondentMode) ...[
            // Respondent Information: Text fields
            CustomTextField(
              controller: _respondentNameController,
              title: 'Respondent Name',
              hintText: 'Enter respondent name',
              isRequired: true,
              capitalization: TextCapitalization.words,
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _respondentAddressController,
              title: 'Address',
              hintText: 'Enter address',
              isRequired: true,
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _respondentContactController,
              title: 'Contact Number',
              hintText: 'Enter contact number',
              isOnlyNumber: true,
              minLength: 10,
              maxLength: 10,
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _respondentAdvocateNameController,
              title: 'Advocate Name',
              hintText: 'Enter advocate name',
              isRequired: true,
              capitalization: TextCapitalization.words,
            ),
          ] else ...[
            // Applicant Information: Text fields
            CustomTextField(
              controller: _applicantNameController,
              title: 'Applicant Name',
              hintText: 'Enter applicant name',
              isRequired: true,
              capitalization: TextCapitalization.words,
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _applicantAddressController,
              title: 'Address',
              hintText: 'Enter address',
              isRequired: true,
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _applicantContactController,
              title: 'Contact Number',
              hintText: 'Enter contact number',
              isOnlyNumber: true,
              minLength: 10,
              maxLength: 10,
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _applicantAdvocateNameController,
              title: 'Advocate Name',
              hintText: 'Enter advocate name',
              isRequired: true,
              capitalization: TextCapitalization.words,
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isCompact = AppBreakpoints.isCompact(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        if (!_checkHasChanges()) {
          Navigator.pop(context);
          return;
        }

        ConfirmationDialog.show(
          context: context,
          title: 'Discard Changes?',
          message:
              'Are you sure you want to discard this case? All entered data will be lost.',
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        child: Container(
          width: isCompact ? double.infinity : 500,
          constraints: BoxConstraints(
            maxWidth: isCompact ? double.infinity : 500,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: !isCompact
                ? const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                  )
                : const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    topRight: Radius.circular(12),
                  ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: colorScheme.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            Icons.add_task_outlined,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'New Case',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: () {
                        if (!_checkHasChanges()) {
                          Navigator.pop(context);
                          return;
                        }

                        ConfirmationDialog.show(
                          context: context,
                          title: 'Discard Changes?',
                          message:
                              'Are you sure you want to discard this case? All entered data will be lost.',
                          confirmText: 'Discard',
                          isDestructive: true,
                          icon: Icons.delete_outline_rounded,
                          onConfirm: () => Navigator.pop(context),
                        );
                      },
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),

              // Form Body
              Expanded(
                child: _isLoadingProceedingsData
                    ? const Center(child: CircularProgressIndicator())
                    : SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Case Identification & Jurisdiction Card
                              SectionCard(
                                title: 'Case Identification & Jurisdiction',
                                icon: CupertinoIcons.doc_on_clipboard_fill,
                                children: [
                                  CustomDropdown<String>(
                                    value: _selectedCourt,
                                    title: 'Court',
                                    hintText: 'Select Court',
                                    isRequired: true,
                                    items: const [
                                      DropdownMenuItem(
                                        value: 'Supreme Court',
                                        child: Text('Supreme Court'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'High Court',
                                        child: Text('High Court'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'Tribunal Court',
                                        child: Text('Tribunal Court'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'District Court',
                                        child: Text('District Court'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'Consumer Forum',
                                        child: Text('Consumer Forum'),
                                      ),
                                    ],
                                    onChanged: (val) {
                                      final courtChanged =
                                          _selectedCourt != val;
                                      setState(() {
                                        _selectedCourt = val;
                                        _clearInvalidCaseType();
                                        if (val != 'Consumer Forum') {
                                          _selectedConsumerForumLevel = null;
                                          _clearConsumerStateAndDistrict();
                                        }
                                        if (val != 'High Court') {
                                          _selectedHighCourt = null;
                                          _selectedBench = null;
                                          _benches = [];
                                        }
                                        // Tribunal Court and Consumer Forum
                                        // share the tribunal selection, so
                                        // switching between them clears it.
                                        if (courtChanged ||
                                            (val != 'Tribunal Court' &&
                                                val != 'Consumer Forum')) {
                                          _selectedTribunal = null;
                                          _selectedTribunalBench = null;
                                          _tribunalBenches = [];
                                          _selectedTribunalSubBench = null;
                                          _tribunalSubBenches = [];
                                          _selectedTribunalLocation = null;
                                          _tribunalLocations = [];
                                        }
                                        if (val == 'Supreme Court') {
                                          // Court-specific fields do not apply
                                          _selectedState = null;
                                          _selectedDistrict = null;
                                          _selectedCourtComplex = null;
                                          _selectedHighCourt = null;
                                          _selectedBench = null;
                                          _benches = [];
                                          _selectedTribunal = null;
                                          _selectedTribunalBench = null;
                                          _tribunalBenches = [];
                                          _selectedTribunalSubBench = null;
                                          _tribunalSubBenches = [];
                                          _selectedTribunalLocation = null;
                                          _tribunalLocations = [];
                                          _courtNumberController.clear();
                                          _districts = [];
                                          _courtComplexes = [];
                                          _districtsSubscription?.cancel();
                                        }
                                        if (val == 'High Court') {
                                          _selectedState = null;
                                          _selectedDistrict = null;
                                          _selectedCourtComplex = null;
                                          _selectedTribunal = null;
                                          _selectedTribunalBench = null;
                                          _tribunalBenches = [];
                                          _selectedTribunalSubBench = null;
                                          _tribunalSubBenches = [];
                                          _selectedTribunalLocation = null;
                                          _tribunalLocations = [];
                                          _courtNumberController.clear();
                                          _judgeController.clear();
                                          _districts = [];
                                          _courtComplexes = [];
                                          _districtsSubscription?.cancel();
                                        }
                                        if (val == 'Tribunal Court' ||
                                            val == 'Consumer Forum') {
                                          _selectedState = null;
                                          _selectedDistrict = null;
                                          _selectedCourtComplex = null;
                                          _selectedHighCourt = null;
                                          _selectedBench = null;
                                          _benches = [];
                                          _courtNumberController.clear();
                                          _judgeController.clear();
                                          _districts = [];
                                          _courtComplexes = [];
                                          _districtsSubscription?.cancel();
                                        }
                                      });
                                      if ((val == 'Tribunal Court' ||
                                              val == 'Consumer Forum') &&
                                          _tribunals.isEmpty &&
                                          !_isLoadingTribunals) {
                                        _fetchTribunals();
                                      }
                                      // Case types are always fetched fresh
                                      // from Supabase whenever the court
                                      // (and therefore the jurisdiction
                                      // matching) changes.
                                      _fetchCaseTypes();
                                    },
                                  ),
                                  // Show High Court selector only when
                                  // Court == 'High Court'. Data comes from
                                  // Supabase `high_court_list`.
                                  if (_selectedCourt == 'High Court' &&
                                      (_isLoadingHighCourts ||
                                          _highCourtsError != null ||
                                          _highCourts.isNotEmpty)) ...[
                                    const SizedBox(height: 16),
                                    _buildHighCourtDropdown(colorScheme),
                                    // Show Bench only when the selected high
                                    // court has benches in Supabase
                                    // `bench_list` (parent_type ==
                                    // 'high_court_list' and parent_id ==
                                    // high_court_list.id) — or while that
                                    // filtered fetch is still loading, so the
                                    // user sees the field populating. Hidden
                                    // entirely when the filter is empty.
                                    if (_selectedHighCourt != null &&
                                        (_isLoadingBenches ||
                                            _benchesError != null ||
                                            _benches.isNotEmpty)) ...[
                                      const SizedBox(height: 16),
                                      _buildBenchDropdown(colorScheme),
                                    ],
                                  ],
                                  // Show Tribunal selector only when
                                  // Court == 'Tribunal Court'. Data comes from
                                  // Supabase `tribunal_list` and `bench_list`.
                                  if (_selectedCourt == 'Tribunal Court' &&
                                      (_isLoadingTribunals ||
                                          _tribunalsError != null ||
                                          _tribunals.isNotEmpty)) ...[
                                    const SizedBox(height: 16),
                                    _buildTribunalDropdown(colorScheme),
                                    // DRT / DRAT location (Supabase
                                    // `tribunal_location_list`) — mandatory
                                    // once the tribunal has locations.
                                    if (_selectedTribunal != null &&
                                        (_isLoadingTribunalLocations ||
                                            _tribunalLocationsError != null ||
                                            _tribunalLocations.isNotEmpty)) ...[
                                      const SizedBox(height: 16),
                                      _buildTribunalLocationDropdown(
                                        colorScheme,
                                      ),
                                    ],
                                    if (_selectedTribunal != null &&
                                        (_isLoadingTribunalBenches ||
                                            _tribunalBenchesError != null ||
                                            _tribunalBenches.isNotEmpty)) ...[
                                      const SizedBox(height: 16),
                                      _buildTribunalBenchDropdown(colorScheme),
                                      if (_selectedTribunalBench != null &&
                                          (_isLoadingTribunalSubBenches ||
                                              _tribunalSubBenchesError !=
                                                  null ||
                                              _tribunalSubBenches
                                                  .isNotEmpty)) ...[
                                        const SizedBox(height: 16),
                                        _buildTribunalSubBenchDropdown(
                                          colorScheme,
                                        ),
                                      ],
                                    ],
                                  ],
                                  // Show Consumer Forum level selector only when
                                  // Court == 'Consumer Forum'.
                                  if (_selectedCourt == 'Consumer Forum') ...[
                                    const SizedBox(height: 16),
                                    _buildConsumerForumLevelDropdown(
                                      colorScheme,
                                    ),
                                    // District level: State → District, and
                                    // State level: State. Both lists come
                                    // from the e-Jagriti Supabase tables
                                    // `consumer_forum_state` /
                                    // `consumer_forum_district`.
                                    if (_usesConsumerStateList &&
                                        _selectedTribunal != null) ...[
                                      const SizedBox(height: 16),
                                      _buildConsumerStateDropdown(colorScheme),
                                      if (_selectedConsumerForumLevel ==
                                              'District' &&
                                          _selectedConsumerState != null) ...[
                                        const SizedBox(height: 16),
                                        _buildConsumerDistrictDropdown(
                                          colorScheme,
                                        ),
                                      ],
                                    ],
                                    // National level: National Forum.
                                    if (_selectedConsumerForumLevel ==
                                        'National') ...[
                                      const SizedBox(height: 16),
                                      _buildNationalForumDropdown(colorScheme),
                                    ],
                                  ],
                                  // Show District Court selectors (State, District,
                                  // Court Complex) when Court == 'District Court'.
                                  if (_selectedCourt == 'District Court') ...[
                                    const SizedBox(height: 16),
                                    _buildStateDropdown(colorScheme),
                                    const SizedBox(height: 16),
                                    _buildDistrictDropdown(colorScheme),
                                    if (_isLoadingCourtComplexes ||
                                        _courtComplexesError != null ||
                                        _courtComplexes.isNotEmpty) ...[
                                      const SizedBox(height: 16),
                                      _buildCourtComplexDropdown(colorScheme),
                                    ],
                                  ],
                                  // Everything below depends on the chosen court,
                                  // so keep it hidden until a court is selected.
                                  if (_selectedCourt != null) ...[
                                    // The Case Type field is rendered only when
                                    // it has content to show (loading, error or
                                    // a non-empty case-type list); when the list
                                    // is empty it is removed from the form
                                    // together with its spacing.
                                    if (_showCaseTypeField) ...[
                                      const SizedBox(height: 16),
                                      CustomDropdown<String>(
                                        key: const ValueKey(
                                          'case_type_dropdown',
                                        ),
                                        value: _selectedCaseType,
                                        title: 'Case Type',
                                        isRequired: true,
                                        isLoading: _isLoadingCaseTypes,
                                        hintText: _getCaseTypeHintText(),
                                        menuEntries: _visibleCaseTypes
                                            .map(
                                              (caseType) =>
                                                  DropdownMenuEntry<String>(
                                                    value:
                                                        _refString(
                                                          caseType,
                                                          'id',
                                                        ) ??
                                                        '',
                                                    label:
                                                        _refString(
                                                          caseType,
                                                          'case_type_name',
                                                        ) ??
                                                        '',
                                                  ),
                                            )
                                            .toList(),
                                        showSearch: true,
                                        searchHintText: 'Search case types...',
                                        onChanged: (val) {
                                          setState(
                                            () => _selectedCaseType = val,
                                          );
                                        },
                                      ),
                                    ],
                                    const SizedBox(height: 16),
                                    CustomTextField(
                                      controller: _caseNumberController,
                                      title: 'Case Number',
                                      hintText: 'Enter case number',
                                      isUpperCase: true,
                                    ),
                                    const SizedBox(height: 16),
                                    CustomTextField(
                                      controller: _diaryNoController,
                                      title: 'Diary No',
                                      hintText: 'Enter diary number',
                                      isOnlyNumber: true,
                                    ),
                                    const SizedBox(height: 16),
                                    CustomTextField(
                                      controller: _caseFilingDateController,
                                      title: 'Case Filing Date',
                                      hintText: 'Select Case Filing Date',
                                      readOnly: true,
                                      showTrailingIcon: true,
                                      trailingIcon: CupertinoIcons.calendar,
                                      onTap: _selectCaseFilingDate,
                                    ),
                                    const SizedBox(height: 16),
                                    CustomTextField(
                                      controller: _cnrNumberController,
                                      title: 'CNR Number',
                                      hintText: 'Enter CNR number',
                                      isUpperCaseAlphanumeric: true,
                                      minLength: 16,
                                      maxLength: 16,
                                    ),
                                    if (_selectedCourt == 'District Court') ...[
                                      const SizedBox(height: 16),
                                      CustomTextField(
                                        controller: _courtNumberController,
                                        title: 'Court Number',
                                        hintText: 'Enter court number',
                                        isUpperCaseAlphanumeric: true,
                                      ),
                                    ],
                                    const SizedBox(height: 16),
                                    CustomTextField(
                                      controller: _judgeController,
                                      title: 'Judge',
                                      hintText: 'Enter judge name',
                                      capitalization: TextCapitalization.words,
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 24),

                              // Investigation Details Card
                              SectionCard(
                                title: 'Investigation Details',
                                icon: Icons.manage_search_rounded,
                                children: [
                                  CustomTextField(
                                    controller: _policeStationController,
                                    title: 'Police Station',
                                    hintText: 'Enter police station name',
                                    capitalization: TextCapitalization.words,
                                  ),
                                  const SizedBox(height: 16),
                                  CustomTextField(
                                    controller: _firNumberController,
                                    title: 'FIR Number',
                                    hintText: 'Enter FIR number',
                                    isNumberWithSlash: true,
                                  ),
                                  const SizedBox(height: 16),
                                  CustomTextField(
                                    controller: _underSectionController,
                                    title: 'Under Section',
                                    hintText: 'e.g. IPC 302, NDPS 20',
                                    isUpperCase: true,
                                  ),
                                  const SizedBox(height: 16),
                                  CustomTextField(
                                    controller: _investigationOfficerController,
                                    title: 'Investigation Officer',
                                    hintText: 'Enter officer name',
                                    capitalization: TextCapitalization.words,
                                  ),
                                  const SizedBox(height: 16),
                                  CustomTextField(
                                    controller:
                                        _investigationOfficerContactController,
                                    title: 'Officer Contact Number',
                                    hintText: 'Enter contact number',
                                    isOnlyNumber: true,
                                    maxLength: 10,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 24),

                              SectionCard(
                                title: 'Proceedings & Representation',
                                icon: Icons.gavel,
                                children: [
                                  CustomDropdown<String>(
                                    value: _selectedCourtProceeding,
                                    title: 'Court Proceeding',
                                    hintText: 'Select Court Proceeding',
                                    isRequired: true,
                                    items: const [
                                      DropdownMenuItem(
                                        value: 'Applicant',
                                        child: Text('Applicant'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'Respondent',
                                        child: Text('Respondent'),
                                      ),
                                    ],
                                    onChanged: (val) {
                                      setState(() {
                                        _selectedCourtProceeding = val;
                                        // Reset all proceedings-related fields
                                        _selectedApplicantClientId = null;
                                        _selectedApplicantAdvocateId = null;
                                        _selectedRespondentClientId = null;
                                        _selectedRespondentAdvocateId = null;
                                        _respondentNameController.clear();
                                        _respondentAddressController.clear();
                                        _respondentContactController.clear();
                                        _respondentAdvocateNameController
                                            .clear();
                                        _applicantNameController.clear();
                                        _applicantAddressController.clear();
                                        _applicantContactController.clear();
                                        _applicantAdvocateNameController
                                            .clear();
                                      });
                                    },
                                  ),

                                  // Conditional nested cards
                                  if (_selectedCourtProceeding != null) ...[
                                    if (_selectedCourtProceeding ==
                                        'Applicant') ...[
                                      const SizedBox(height: 8),
                                      // Main section: Applicant (Client + Advocate)
                                      _buildProceedingsNestedCard(
                                        // Stable keys: DateTime.now() keys
                                        // recreated this whole subtree (with
                                        // all its text fields/dropdowns) on
                                        // EVERY parent rebuild -> high CPU +
                                        // lost input. Values sync via
                                        // didUpdateWidget/onChanged instead.
                                        key: const ValueKey(
                                          'applicant_client_card',
                                        ),
                                        context: context,
                                        title: 'Applicant Details',
                                        icon: CupertinoIcons.person_fill,
                                        iconColor: colorScheme.primary,
                                        isClientSide: true,
                                      ),
                                      const SizedBox(height: 8),
                                      // Secondary section: Respondent (Text fields)
                                      _buildProceedingsNestedCard(
                                        key: const ValueKey(
                                          'respondent_info_card',
                                        ),
                                        context: context,
                                        title: 'Respondent Details',
                                        icon: CupertinoIcons.person_fill,
                                        iconColor: colorScheme.primary,
                                        isClientSide: false,
                                      ),
                                    ] else ...[
                                      const SizedBox(height: 8),
                                      // Main section: Respondent (Client + Advocate)
                                      _buildProceedingsNestedCard(
                                        key: const ValueKey(
                                          'respondent_client_card',
                                        ),
                                        context: context,
                                        title: 'Respondent Details',
                                        icon: CupertinoIcons.person_fill,
                                        iconColor: colorScheme.primary,
                                        isClientSide: true,
                                        isRespondentMode: true,
                                      ),
                                      const SizedBox(height: 8),
                                      // Secondary section: Applicant (Text fields)
                                      _buildProceedingsNestedCard(
                                        key: const ValueKey(
                                          'applicant_info_card',
                                        ),
                                        context: context,
                                        title: 'Applicant Details',
                                        icon: CupertinoIcons.person_fill,
                                        iconColor: colorScheme.primary,
                                        isClientSide: false,
                                        isRespondentMode: true,
                                      ),
                                    ],
                                  ],
                                ],
                              ),
                              const SizedBox(height: 24),

                              // Case Status & Verdict Card
                              SectionCard(
                                title: 'Case Status & Verdict',
                                icon: Icons.verified_outlined,
                                children: [
                                  CustomDropdown<String>(
                                    value: _selectedCaseStatus,
                                    title: 'Case Status',
                                    hintText: 'Select case status',
                                    isRequired: true,
                                    items: const [
                                      DropdownMenuItem(
                                        value: 'Ongoing',
                                        child: Text('Ongoing'),
                                      ),
                                      DropdownMenuItem(
                                        value: 'Closed',
                                        child: Text('Closed'),
                                      ),
                                    ],
                                    onChanged: (val) {
                                      setState(() {
                                        _selectedCaseStatus = val;
                                        // Clear decision date and verdict if status is not Closed
                                        if (val != 'Closed') {
                                          _selectedDecisionDate = null;
                                          _decisionDateController.clear();
                                          _selectedVerdict = null;
                                        }
                                      });
                                    },
                                  ),
                                  if (_selectedCaseStatus == 'Closed') ...[
                                    const SizedBox(height: 16),
                                    CustomTextField(
                                      controller: _decisionDateController,
                                      title: 'Decision Date',
                                      hintText: 'Select decision date',
                                      readOnly: true,
                                      showTrailingIcon: true,
                                      trailingIcon: CupertinoIcons.calendar,
                                      isRequired: true,
                                      onTap: _selectDecisionDate,
                                    ),
                                    const SizedBox(height: 16),
                                    CustomDropdown<String>(
                                      value: _selectedVerdict,
                                      title: 'Verdict',
                                      hintText: 'Select verdict',
                                      isRequired: true,
                                      items: const [
                                        DropdownMenuItem(
                                          value: 'Won',
                                          child: Text('Won'),
                                        ),
                                        DropdownMenuItem(
                                          value: 'Lost',
                                          child: Text('Lost'),
                                        ),
                                        DropdownMenuItem(
                                          value: 'Withdrawn',
                                          child: Text('Withdrawn'),
                                        ),
                                      ],
                                      onChanged: (val) {
                                        setState(() {
                                          _selectedVerdict = val;
                                        });
                                      },
                                    ),
                                    const SizedBox(height: 16),
                                    _buildFilePicker(
                                      title: 'Final Order Judgement File',
                                      fileName: _finalOrderFileName,
                                      onTap: _pickFinalOrderPdf,
                                      theme: theme,
                                      colorScheme: colorScheme,
                                      isLoading: _isPickingFinalOrder,
                                      isRequired: true,
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 24),

                              // Hearing Details Card
                              SectionCard(
                                title: 'Hearing Details',
                                icon: Icons.calendar_today,
                                children: [
                                  if (_hearings.isEmpty)
                                    Container(
                                      padding: const EdgeInsets.all(16),
                                      decoration: BoxDecoration(
                                        color: colorScheme
                                            .surfaceContainerHighest
                                            .withValues(alpha: 0.2),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: colorScheme.outline.withValues(
                                            alpha: 0.8,
                                          ),
                                        ),
                                      ),
                                      child: Center(
                                        child: Text(
                                          'No hearings added yet',
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                color: colorScheme.onSurface
                                                    .withValues(alpha: 0.6),
                                              ),
                                        ),
                                      ),
                                    )
                                  else
                                    ..._hearings.asMap().entries.map((entry) {
                                      return _buildHearingMiniCard(
                                        context: context,
                                        hearing: entry.value,
                                        index: entry.key,
                                      );
                                    }),
                                  const SizedBox(height: 16),
                                  OutlinedButton.icon(
                                    onPressed: _addHearing,
                                    icon: const Icon(Icons.add_rounded),
                                    label: const Text('Add New Hearing'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: colorScheme.primary,
                                      side: BorderSide(
                                        color: colorScheme.primary,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 12,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
              ),

              // Action Buttons
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(
                      color: colorScheme.outline.withValues(alpha: 0.6),
                    ),
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isSaving ? null : _handleSave,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 0,
                    ),
                    child: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Add Case',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
