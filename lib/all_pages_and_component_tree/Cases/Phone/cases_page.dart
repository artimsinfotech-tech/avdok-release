import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';

import '../Common/case_card.dart';
import '../Common/add_new_case.dart';
import '../Common/case_edit_comp.dart';
import '../Common/advocate_log.dart';
import '../Common/Functions/case_next_date.dart';
import '../Common/Functions/cases_list_sync.dart';
import 'case_details_bottom_sheet.dart';
import '../../../Global/widgets/filter_chip_widget.dart';
import '../../../Global/Components/stat_card.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../Global/widgets/file_viewer.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/functions/user_permission.dart';
import '../../../Global/functions/home_tab_request.dart';
import '../../../services/globals.dart';
import '../../../database/database.dart';
import '../../../services/approval_service.dart';
import '../../../services/supabase_ref_fetch_service.dart';
import 'dart:convert';
import 'package:uuid/uuid.dart';
import '../../Calendar/Common/add_or_edit_hearing_date.dart';
import '../../../database/local_to_cloud.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/functions/notification_recipients.dart';
import 'package:avdok/services/hierarchy.dart';

class CasesPage extends StatefulWidget {
  const CasesPage({super.key});

  @override
  State<CasesPage> createState() => _CasesPageState();
}

class _CasesPageState extends State<CasesPage> {
  final TextEditingController _searchController = TextEditingController();
  late FocusNode _searchFocusNode;
  final BehaviorSubject<String> _searchSubject = BehaviorSubject<String>.seeded(
    '',
  );
  String _selectedFilter = 'All';
  bool _isAdmin = false;
  Permission? _casePermission;
  bool _canUpdateCase = false;
  bool _canCreateCase = false;
  List<String> _pendingCaseIds = [];
  StreamSubscription<Permission>? _permissionSub;
  StreamSubscription<List<Case>>? _casesSub;
  StreamSubscription<List<Client>>? _clientsSub;
  StreamSubscription<List<AppUser>>? _usersSub;
  StreamSubscription<List<HearingDate>>? _hearingDatesSub;
  StreamSubscription<List<District>>? _districtsSub;
  StreamSubscription<List<String>>? _pendingApprovalsSub;
  StreamSubscription<List<String>>? _hearingApprovalSub;
  List<String> _pendingHearingDateIds = [];
  List<Case> _cases = [];
  List<Client> _clients = [];
  // ── Court reference data (fetched straight from Supabase) ──────────────
  //
  // The reference tables (case_type, court_complex) are no longer mirrored
  // in local Drift (schema v124) — these lists load live from Supabase via
  // [SupabaseRefFetchService] and are only used to resolve display names
  // for each case row.
  List<Map<String, dynamic>> _courtComplexes = [];
  bool _isLoadingCourtComplexes = true;
  String? _courtComplexesError;
  int _courtComplexesFetchToken = 0;

  String? _refString(Map<String, dynamic> row, String key) =>
      row[key]?.toString();
  List<AppUser> _users = [];
  List<HearingDate> _hearingDates = [];
  List<District> _districts = [];
  late Stream<Map<String, dynamic>> _casesDataStream;

  // Partial sync: server totals, search and older cases for a large firm.
  final _listSync = CasesListSync();
  // Cases rendered at once; "Show more" raises it.
  static const _pageSize = 100;
  int _displayLimit = _pageSize;

  final List<String> _filters = ['All', 'Ongoing', 'Closed', kNoNextDateFilter];

  @override
  void initState() {
    super.initState();
    _isAdmin = Globals.userDetails?.admin == true;
    _setupPermissionStream();
    _setupCasesStream();
    _setupClientsStream();
    _fetchCourtComplexes();
    SupabaseRefFetchService.caseTypeNameById.addListener(_onCaseTypeNames);
    SupabaseRefFetchService.watchCaseTypeNames();
    _setupUsersStream();
    _setupHearingDatesStream();
    _setupDistrictsStream();
    _setupPendingApprovalsStream();
    _setupHearingApprovalStream();
    _searchFocusNode = FocusNode();
    _searchController.addListener(() {
      if (_searchController.text != _searchSubject.value) {
        _displayLimit = _pageSize;
        _listSync.search(_searchController.text);
      }
      _searchSubject.add(_searchController.text);
    });
    _listSync.addListener(_onListSync);
    unawaited(_listSync.start());

    _casesDataStream = Rx.combineLatest2(
      _getCasesStream(),
      ApprovalService.watchPendingApprovalIds('cases'),
      (cases, pendingIds) => {'cases': cases, 'pendingIds': pendingIds},
    ).shareValue();

    CasesFilterRequest.pending.addListener(_onFilterRequest);
    // The dashboard may have asked for a filter before this page was built.
    _onFilterRequest();
    _filterListenerReady = true;
  }

  bool _filterListenerReady = false;

  /// Applies a status filter asked for from elsewhere (the dashboard alert).
  void _onFilterRequest() {
    final filter = CasesFilterRequest.take();
    if (filter == null || !_filters.contains(filter)) return;
    _searchController.clear();
    _searchSubject.add('');
    _selectFilter(filter);
    if (_filterListenerReady && mounted) setState(() {});
  }

  void _onListSync() {
    if (mounted) setState(() {});
  }

  /// Switches the status filter (call inside or before a setState).
  void _selectFilter(String filter) {
    _selectedFilter = filter;
    _displayLimit = _pageSize;
    if (filter == kNoNextDateFilter) {
      unawaited(_listSync.ensureNextDateCases(_visibleAdvocateIds()));
    }
  }

  /// Advocates whose cases this user may see (null: every case), for the
  /// server totals.
  Set<String>? _visibleAdvocateIds() {
    final currentUserId = Globals.userDetails?.id;
    final isAdmin =
        Globals.userDetails?.admin == true ||
        Globals.userDetails?.adminAdvocate == true ||
        Globals.userDetails?.designationId == null;
    if (isAdmin || (_casePermission?.hasCanViewAll ?? false)) return null;
    if (currentUserId == null) return const {};
    return {currentUserId, ..._getAllSubordinateIds(currentUserId)};
  }

  @override
  void dispose() {
    SupabaseRefFetchService.caseTypeNameById.removeListener(_onCaseTypeNames);
    CasesFilterRequest.pending.removeListener(_onFilterRequest);
    _listSync.removeListener(_onListSync);
    _listSync.dispose();
    _permissionSub?.cancel();
    _casesSub?.cancel();
    _clientsSub?.cancel();
    _usersSub?.cancel();
    _hearingDatesSub?.cancel();
    _districtsSub?.cancel();
    _pendingApprovalsSub?.cancel();
    _hearingApprovalSub?.cancel();
    _searchFocusNode.dispose();
    _searchController.dispose();
    _searchSubject.close();
    super.dispose();
  }

  // ─── Stream Setup Methods ───

  void _setupCasesStream() {
    _casesSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.cases)
      ..where((t) => t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    _casesSub = query.watch().listen((cases) {
      if (mounted) {
        setState(() {
          _cases = cases;
        });
        _listSync.refreshCounts(_visibleAdvocateIds());
      }
    });
  }

  Stream<List<Case>> _getCasesStream() {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.cases)
      ..where((t) => t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    return query.watch();
  }

  void _setupClientsStream() {
    _clientsSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.clients)
      ..where((t) => t.rowDeleted.equals(false));

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    _clientsSub = query.watch().listen((clients) {
      if (mounted) {
        setState(() {
          _clients = clients;
        });
      }
    });
  }

  // ── Supabase-backed reference fetches ──────────────────────────────────
  // Each fetch is guarded by a monotonic token so only the latest request
  // publishes its result. Failures set the per-list error flag and keep the
  // loading flag off so the names resolvers below stop reporting stale data.

  Future<void> _fetchCourtComplexes() async {
    final token = ++_courtComplexesFetchToken;
    if (mounted) {
      setState(() {
        _isLoadingCourtComplexes = true;
        _courtComplexesError = null;
      });
    }
    try {
      final rows = await SupabaseRefFetchService.fetchCourtComplexes();
      if (!mounted || token != _courtComplexesFetchToken) return;
      setState(() {
        _courtComplexes = rows;
        _isLoadingCourtComplexes = false;
      });
    } catch (e) {
      debugPrint('CasesPage: failed to fetch court complexes: $e');
      if (!mounted || token != _courtComplexesFetchToken) return;
      setState(() {
        _isLoadingCourtComplexes = false;
        _courtComplexesError = e.toString();
      });
    }
  }

  /// Case type names arrive per id (see [SupabaseRefFetchService.
  /// caseTypeNameById]); the whole table is never downloaded here.
  void _onCaseTypeNames() {
    if (mounted) setState(() {});
  }

  void _setupUsersStream() {
    _usersSub?.cancel();
    final db = AppDatabase.instance;

    final query = db.select(db.appUsers)
      ..where((t) => t.rowDeleted.equals(false));

    _usersSub = query.watch().listen((users) {
      if (mounted) {
        setState(() {
          _users = users;
        });
        _listSync.refreshCounts(_visibleAdvocateIds());
      }
    });
  }

  void _setupHearingDatesStream() {
    _hearingDatesSub?.cancel();
    final db = AppDatabase.instance;

    final query = db.select(db.hearingDates)
      ..where((t) => t.rowDeleted.equals(false));

    _hearingDatesSub = query.watch().listen((hearingDates) {
      if (mounted) {
        setState(() {
          _hearingDates = hearingDates;
        });
      }
    });
  }

  void _setupDistrictsStream() {
    _districtsSub?.cancel();
    final db = AppDatabase.instance;

    // Districts are global — no firm filter.
    final query = db.select(db.districts)
      ..where((t) => t.rowDeleted.equals(false));

    _districtsSub = query.watch().listen((districts) {
      if (mounted) {
        setState(() {
          _districts = districts;
        });
      }
    });
  }

  void _setupPendingApprovalsStream() {
    _pendingApprovalsSub?.cancel();
    _pendingApprovalsSub = ApprovalService.watchPendingApprovalIds('cases')
        .listen((pendingIds) {
          if (mounted) {
            setState(() {
              _pendingCaseIds = pendingIds;
            });
          }
        });
  }

  void _setupHearingApprovalStream() {
    _hearingApprovalSub?.cancel();
    _hearingApprovalSub =
        ApprovalService.watchPendingApprovalIds('hearing_date').listen((
          pendingIds,
        ) {
          if (mounted) {
            setState(() {
              _pendingHearingDateIds = pendingIds;
            });
          }
        });
  }

  void _setupPermissionStream() {
    _permissionSub?.cancel();
    _permissionSub = watchUserPermission('cases').listen((perm) {
      if (mounted) {
        setState(() {
          _casePermission = perm;
          _canUpdateCase = perm.hasCanUpdate;
          _listSync.refreshCounts(_visibleAdvocateIds());
          _canCreateCase = _isAdmin || (perm.canCreate.contains('cases'));
        });
      }
    });
  }

  // ─── Data Resolvers ───

  /// Build a set of all subordinate user IDs (direct and indirect) for a given user
  Set<String> _getAllSubordinateIds(String userId) {
    final Set<String> subordinateIds = {};
    final List<String> queue = [userId];

    while (queue.isNotEmpty) {
      final currentId = queue.removeLast();

      // Find all users assigned to the current user
      final directSubordinates = _users.where(
        (u) => !u.rowDeleted && u.managerIdList.contains(currentId),
      );

      for (final subordinate in directSubordinates) {
        if (!subordinateIds.contains(subordinate.id)) {
          subordinateIds.add(subordinate.id);
          queue.add(subordinate.id);
        }
      }
    }

    return subordinateIds;
  }

  Map<String, String?> _getCaseNames(Case caseItem) {
    final courtProceeding = caseItem.courtProceeding;
    String? applicantName;
    String? respondentName;
    String? courtComplexName;
    String? caseTypeName;
    String? advocateName;
    String? districtName;

    if (courtProceeding == 'Applicant') {
      if (caseItem.applicantClientId != null) {
        final client = _clients.firstWhere(
          (c) => c.id == caseItem.applicantClientId,
          orElse: () => Client(
            id: '',
            createdAt: DateTime.now(),
            org: false,
            rowDeleted: false,
          ),
        );
        applicantName = client.name;
      }
      respondentName = caseItem.respondentName;
      if (caseItem.applicantAdvocateId != null) {
        final user = _users.firstWhere(
          (u) => u.id == caseItem.applicantAdvocateId,
          orElse: () => AppUser(
            id: '',
            createdAt: DateTime.now(),
            hasEnrolementNo: false,
            terminated: false,
            adminAdvocate: false,
            firmCreated: false,
            userDetailsCreated: false,
            employeeFirstLogin: false,
            emailVerifiedForEmp: false,
            rowDeleted: false,
          ),
        );
        advocateName = user.name;
      }
    } else if (courtProceeding == 'Respondent') {
      applicantName = caseItem.applicantName;
      if (caseItem.respondentClientId != null) {
        final client = _clients.firstWhere(
          (c) => c.id == caseItem.respondentClientId,
          orElse: () => Client(
            id: '',
            createdAt: DateTime.now(),
            org: false,
            rowDeleted: false,
          ),
        );
        respondentName = client.name;
      }
      if (caseItem.respondentAdvocateId != null) {
        final user = _users.firstWhere(
          (u) => u.id == caseItem.respondentAdvocateId,
          orElse: () => AppUser(
            id: '',
            createdAt: DateTime.now(),
            hasEnrolementNo: false,
            terminated: false,
            adminAdvocate: false,
            firmCreated: false,
            userDetailsCreated: false,
            employeeFirstLogin: false,
            emailVerifiedForEmp: false,
            rowDeleted: false,
          ),
        );
        advocateName = user.name;
      }
    } else {
      applicantName = caseItem.applicantName;
      respondentName = caseItem.respondentName;
    }

    courtComplexName = caseItem.courtComplex;
    if ((courtComplexName == null || courtComplexName.isEmpty) &&
        caseItem.courtComplexId != null) {
      // While loading, or after a failed fetch, leave the name unresolved
      // instead of showing 'N/A' with stale data.
      if (!_isLoadingCourtComplexes && _courtComplexesError == null) {
        final courtComplex = _courtComplexes.firstWhere(
          (cc) => _refString(cc, 'id') == caseItem.courtComplexId,
          orElse: () => const <String, dynamic>{},
        );
        courtComplexName = _refString(courtComplex, 'court_complex_name');
      }
    }

    caseTypeName = caseItem.caseType;
    if (caseItem.caseType != null) {
      final resolved =
          SupabaseRefFetchService.caseTypeNameById.value[caseItem.caseType];
      if (resolved != null && resolved.isNotEmpty) caseTypeName = resolved;
    }

    districtName = caseItem.district;
    if ((districtName == null || districtName.isEmpty) &&
        caseItem.districtId != null) {
      final district = _districts.firstWhere(
        (d) => d.id == caseItem.districtId,
        orElse: () =>
            District(id: '', createdAt: DateTime.now(), rowDeleted: false),
      );
      districtName = district.districtName;
    }

    return {
      'applicant': applicantName,
      'respondent': respondentName,
      'courtComplex': courtComplexName,
      'caseType': caseTypeName,
      'advocate': advocateName,
      'district': districtName,
    };
  }

  DateTime? _getLatestHearingDate(String caseId) {
    final caseHearingDates = _hearingDates
        .where((h) => h.caseId == caseId && h.date != null)
        .toList();

    if (caseHearingDates.isEmpty) return null;

    caseHearingDates.sort((a, b) => a.date!.compareTo(b.date!));
    return caseHearingDates.last.date!;
  }

  // ─── Filtering ───

  List<Case> _filterCases(List<Case> cases) {
    final searchQuery = _searchSubject.value.toLowerCase();
    final currentUserId = Globals.userDetails?.id;
    final isAdmin =
        Globals.userDetails?.admin == true ||
        Globals.userDetails?.adminAdvocate == true ||
        Globals.userDetails?.designationId == null;
    final canViewAll = isAdmin || (_casePermission?.hasCanViewAll ?? false);

    // Build hierarchy-aware visible user IDs
    final Set<String> visibleUserIds = {};
    if (currentUserId != null && !canViewAll) {
      visibleUserIds.add(currentUserId);
      visibleUserIds.addAll(_getAllSubordinateIds(currentUserId));
    }

    final needsNextDate = _selectedFilter == kNoNextDateFilter
        ? caseIdsNeedingNextDate(cases, _hearingDates)
        : const <String>{};

    return cases.where((caseItem) {
      if (!canViewAll && currentUserId != null) {
        final isApplicantAdvocate = visibleUserIds.contains(
          caseItem.applicantAdvocateId,
        );
        final isRespondentAdvocate = visibleUserIds.contains(
          caseItem.respondentAdvocateId,
        );
        if (!isApplicantAdvocate && !isRespondentAdvocate) return false;
      }

      if (_selectedFilter == 'Ongoing' && caseItem.caseStatus == 'Closed') {
        return false;
      }
      if (_selectedFilter == 'Closed' && caseItem.caseStatus != 'Closed') {
        return false;
      }
      if (_selectedFilter == kNoNextDateFilter &&
          !needsNextDate.contains(caseItem.id)) {
        return false;
      }

      if (searchQuery.isNotEmpty) {
        final caseNumber = (caseItem.caseNumber ?? '').toLowerCase();
        final names = _getCaseNames(caseItem);
        final applicantName = (names['applicant'] ?? '').toLowerCase();
        final respondentName = (names['respondent'] ?? '').toLowerCase();
        final rawApplicantName = (caseItem.applicantName ?? '').toLowerCase();
        final rawRespondentName = (caseItem.respondentName ?? '').toLowerCase();
        final cnr = (caseItem.cnrNumber ?? '').toLowerCase();
        final diary = (caseItem.diaryNo ?? '').toLowerCase();

        return caseNumber.contains(searchQuery) ||
            cnr.contains(searchQuery) ||
            diary.contains(searchQuery) ||
            applicantName.contains(searchQuery) ||
            respondentName.contains(searchQuery) ||
            rawApplicantName.contains(searchQuery) ||
            rawRespondentName.contains(searchQuery);
      }

      return true;
    }).toList();
  }

  bool _isCaseVisible(String caseId) {
    final currentUserId = Globals.userDetails?.id;
    final isAdmin =
        Globals.userDetails?.admin == true ||
        Globals.userDetails?.adminAdvocate == true ||
        Globals.userDetails?.designationId == null;
    final canViewAll = isAdmin || (_casePermission?.hasCanViewAll ?? false);

    if (canViewAll) return true;

    final caseItem = _cases.where((c) => c.id == caseId).firstOrNull;
    if (caseItem == null || currentUserId == null) return false;

    // Build hierarchy-aware visible user IDs
    final Set<String> visibleUserIds = {currentUserId};
    visibleUserIds.addAll(_getAllSubordinateIds(currentUserId));

    return visibleUserIds.contains(caseItem.applicantAdvocateId) ||
        visibleUserIds.contains(caseItem.respondentAdvocateId);
  }

  // ─── Actions ───

  void _handleCaseTap(String caseId) {
    if (!_isCaseVisible(caseId)) return;
    final caseItem = _cases.where((c) => c.id == caseId).firstOrNull;
    if (caseItem == null) return;

    final details = CaseDetailsBottomSheet(
      caseItem: caseItem,
      names: _getCaseNames(caseItem),
      clients: _clients,
      users: _users,
      courtComplexes: _courtComplexes,
      districts: _districts,
      hearingDates: _hearingDates,
      cases: _cases,
      pendingCaseIds: _pendingCaseIds,
      canUpdateCase: _canUpdateCase,
      isAdmin: _isAdmin,
      casePermission: _casePermission,
      onDataChanged: () {
        if (mounted) setState(() {});
      },
      buildDetailRow: _buildDetailRow,
      buildFileDetailRow: _buildFileDetailRow,
      buildHearingTimeline: _buildHearingTimeline,
      buildProceedingsNestedCard: _buildProceedingsNestedCard,
      handleEditClick: _handleEditClick,
    );
    if (!AppBreakpoints.isCompact(context)) {
      showGeneralDialog(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Dismiss',
        barrierColor: Colors.black.withValues(alpha: 0.5),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (ctx, animation, secondaryAnimation) => Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: details,
            ),
          ),
        ),
        transitionBuilder: (ctx, animation, secondaryAnimation, child) =>
            SlideTransition(
              position:
                  Tween<Offset>(
                    begin: const Offset(1, 0),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(
                      parent: animation,
                      curve: Curves.easeInOutCubic,
                    ),
                  ),
              child: child,
            ),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => details,
    );
  }

  void _handleEditClick(String caseId, String sectionName) async {
    if (_pendingCaseIds.contains(caseId)) {
      ToastService.show(
        'This case is pending approval. You cannot edit $sectionName yet.',
        type: ToastType.error,
      );
      return;
    }

    if (sectionName == 'Investigation Details') {
      final caseItem = _cases.where((c) => c.id == caseId).firstOrNull;
      if (caseItem == null) return;
      if (!mounted) return;
      CaseEditDialog.showInvestigationEdit(
        context: context,
        caseItem: caseItem,
        colorScheme: Theme.of(context).colorScheme,
        textTheme: Theme.of(context).textTheme,
        onSave: () => setState(() {}),
      );
    } else if (sectionName == 'Proceedings & Representation') {
      final caseItem = _cases.where((c) => c.id == caseId).firstOrNull;
      if (caseItem == null) return;

      bool canCreateClient = false;
      if (_isAdmin) {
        canCreateClient = true;
      } else {
        try {
          final clientPerm = await userPermission('client');
          canCreateClient = clientPerm.hasCanCreate;
        } catch (_) {
          canCreateClient = false;
        }
      }

      final canViewAllAdvocates =
          _isAdmin || (_casePermission?.hasCanViewAll ?? false);

      if (!mounted) return;

      CaseEditDialog.showProceedingsEdit(
        context: context,
        caseItem: caseItem,
        clients: _clients,
        advocates: _users
            .where((u) => u.hasEnrolementNo && !u.terminated)
            .toList(),
        canCreateClient: canCreateClient,
        canViewAllAdvocates: canViewAllAdvocates,
        colorScheme: Theme.of(context).colorScheme,
        textTheme: Theme.of(context).textTheme,
        onSave: () {
          setState(() {});
        },
      );
    } else {
      ToastService.show(
        'Edit $sectionName - Coming Soon',
        type: ToastType.success,
      );
    }
  }

  Widget _buildDetailRow(
    IconData icon,
    String label,
    String? value, {
    Widget? trailing,
    VoidCallback? trailingOnTap,
  }) {
    // Empty or missing values are not shown.
    if (value == null || value.trim().isEmpty || value == 'N/A') {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          SizedBox(
            width: 140,
            child: Text(
              '$label:',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.7),
                fontWeight: FontWeight.normal,
              ),
            ),
          ),
          if (trailing != null)
            trailingOnTap != null
                ? GestureDetector(onTap: trailingOnTap, child: trailing)
                : trailing,
        ],
      ),
    );
  }

  Widget _buildFileDetailRow(IconData icon, String label, String? filePath) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          SizedBox(
            width: 140,
            child: Text(
              '$label:',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          ElevatedButton.icon(
            onPressed: filePath != null && filePath.isNotEmpty
                ? () => openFileViewer(context, filePath, title: label)
                : null,
            icon: const Icon(Icons.picture_as_pdf, size: 18),
            label: const Text('View File'),
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              backgroundColor: colorScheme.primaryContainer,
              foregroundColor: colorScheme.onPrimaryContainer,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProceedingsNestedCard(
    BuildContext context, {
    required String title,
    required IconData icon,
    required Color iconColor,
    required bool isApplicant,
    required bool showStar,
    required Case caseItem,
    required ThemeData theme,
    required ColorScheme colorScheme,
  }) {
    final courtProceeding = caseItem.courtProceeding;
    final isClientSide =
        (isApplicant && courtProceeding == 'Applicant') ||
        (!isApplicant && courtProceeding == 'Respondent');

    void showAdvocateLog(bool forApplicant) {
      final log = AdvocateLog(caseId: caseItem.id, isApplicant: forApplicant);
      if (AppBreakpoints.isCompact(context)) {
        showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (ctx) =>
              SizedBox(height: MediaQuery.sizeOf(ctx).height * 0.9, child: log),
        );
      } else {
        showGeneralDialog(
          context: context,
          barrierDismissible: true,
          barrierLabel: 'Dismiss',
          barrierColor: Colors.black.withValues(alpha: 0.5),
          transitionDuration: const Duration(milliseconds: 300),
          pageBuilder: (ctx, animation, secondaryAnimation) => Align(
            alignment: Alignment.centerRight,
            child: Material(
              color: Colors.transparent,
              child: SizedBox(width: 500, height: double.infinity, child: log),
            ),
          ),
          transitionBuilder: (ctx, animation, secondaryAnimation, child) =>
              SlideTransition(
                position:
                    Tween<Offset>(
                      begin: const Offset(1, 0),
                      end: Offset.zero,
                    ).animate(
                      CurvedAnimation(
                        parent: animation,
                        curve: Curves.easeInOutCubic,
                      ),
                    ),
                child: child,
              ),
        );
      }
    }

    return Container(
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
              if (showStar) ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.star_rounded,
                  color: Colors.amber.shade700,
                  size: 20,
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.8), height: 1),
          const SizedBox(height: 12),
          if (isClientSide) ...[
            if (isApplicant) ...[
              _buildDetailRow(
                Icons.person_outline,
                'Applicant Name',
                caseItem.applicantClientId != null
                    ? _clients
                              .firstWhere(
                                (c) => c.id == caseItem.applicantClientId,
                                orElse: () => Client(
                                  id: '',
                                  createdAt: DateTime.now(),
                                  org: false,
                                  rowDeleted: false,
                                ),
                              )
                              .name ??
                          'N/A'
                    : 'N/A',
              ),
              _buildDetailRow(
                Icons.location_on_outlined,
                'Address',
                caseItem.applicantClientId != null
                    ? _clients
                              .firstWhere(
                                (c) => c.id == caseItem.applicantClientId,
                                orElse: () => Client(
                                  id: '',
                                  createdAt: DateTime.now(),
                                  org: false,
                                  rowDeleted: false,
                                ),
                              )
                              .address ??
                          'N/A'
                    : 'N/A',
              ),
              _buildDetailRow(
                Icons.phone_outlined,
                'Contact Number',
                caseItem.applicantClientId != null
                    ? _clients
                              .firstWhere(
                                (c) => c.id == caseItem.applicantClientId,
                                orElse: () => Client(
                                  id: '',
                                  createdAt: DateTime.now(),
                                  org: false,
                                  rowDeleted: false,
                                ),
                              )
                              .contactNumber1 ??
                          'N/A'
                    : 'N/A',
              ),
              _buildDetailRow(
                Icons.gavel_outlined,
                'Advocate Name',
                caseItem.applicantAdvocateId != null
                    ? _users
                              .firstWhere(
                                (u) => u.id == caseItem.applicantAdvocateId,
                                orElse: () => AppUser(
                                  id: '',
                                  createdAt: DateTime.now(),
                                  hasEnrolementNo: false,
                                  terminated: false,
                                  adminAdvocate: false,
                                  firmCreated: false,
                                  userDetailsCreated: false,
                                  employeeFirstLogin: false,
                                  emailVerifiedForEmp: false,
                                  rowDeleted: false,
                                ),
                              )
                              .name ??
                          'N/A'
                    : 'N/A',
                trailing: Icon(
                  Icons.history_rounded,
                  size: 18,
                  color: colorScheme.primary,
                ),
                trailingOnTap: caseItem.applicantAdvocateId != null
                    ? () => showAdvocateLog(true)
                    : null,
              ),
            ] else ...[
              _buildDetailRow(
                Icons.person_outline,
                'Respondent Name',
                caseItem.respondentClientId != null
                    ? _clients
                              .firstWhere(
                                (c) => c.id == caseItem.respondentClientId,
                                orElse: () => Client(
                                  id: '',
                                  createdAt: DateTime.now(),
                                  org: false,
                                  rowDeleted: false,
                                ),
                              )
                              .name ??
                          'N/A'
                    : 'N/A',
              ),
              _buildDetailRow(
                Icons.location_on_outlined,
                'Address',
                caseItem.respondentClientId != null
                    ? _clients
                              .firstWhere(
                                (c) => c.id == caseItem.respondentClientId,
                                orElse: () => Client(
                                  id: '',
                                  createdAt: DateTime.now(),
                                  org: false,
                                  rowDeleted: false,
                                ),
                              )
                              .address ??
                          'N/A'
                    : 'N/A',
              ),
              _buildDetailRow(
                Icons.phone_outlined,
                'Contact Number',
                caseItem.respondentClientId != null
                    ? _clients
                              .firstWhere(
                                (c) => c.id == caseItem.respondentClientId,
                                orElse: () => Client(
                                  id: '',
                                  createdAt: DateTime.now(),
                                  org: false,
                                  rowDeleted: false,
                                ),
                              )
                              .contactNumber1 ??
                          'N/A'
                    : 'N/A',
              ),
              _buildDetailRow(
                Icons.gavel_outlined,
                'Advocate Name',
                caseItem.respondentAdvocateId != null
                    ? _users
                              .firstWhere(
                                (u) => u.id == caseItem.respondentAdvocateId,
                                orElse: () => AppUser(
                                  id: '',
                                  createdAt: DateTime.now(),
                                  hasEnrolementNo: false,
                                  terminated: false,
                                  adminAdvocate: false,
                                  firmCreated: false,
                                  userDetailsCreated: false,
                                  employeeFirstLogin: false,
                                  emailVerifiedForEmp: false,
                                  rowDeleted: false,
                                ),
                              )
                              .name ??
                          'N/A'
                    : 'N/A',
                trailing: Icon(
                  Icons.history_rounded,
                  size: 18,
                  color: colorScheme.primary,
                ),
                trailingOnTap: caseItem.respondentAdvocateId != null
                    ? () => showAdvocateLog(false)
                    : null,
              ),
            ],
          ] else ...[
            if (isApplicant) ...[
              _buildDetailRow(
                Icons.person_outline,
                'Applicant Name',
                caseItem.applicantName,
              ),
              _buildDetailRow(
                Icons.location_on_outlined,
                'Address',
                caseItem.applicantAddress,
              ),
              _buildDetailRow(
                Icons.phone_outlined,
                'Contact Number',
                caseItem.applicantContactNumber,
              ),
              _buildDetailRow(
                Icons.gavel_outlined,
                'Advocate Name',
                caseItem.applicantAdvocateName,
                trailing: IconButton(
                  onPressed: caseItem.applicantAdvocateName != null
                      ? () => showAdvocateLog(true)
                      : null,
                  icon: Icon(Icons.history_rounded, size: 18),
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(),
                  tooltip: 'View Logs',
                ),
              ),
            ] else ...[
              _buildDetailRow(
                Icons.person_outline,
                'Respondent Name',
                caseItem.respondentName,
              ),
              _buildDetailRow(
                Icons.location_on_outlined,
                'Address',
                caseItem.respondentAddress,
              ),
              _buildDetailRow(
                Icons.phone_outlined,
                'Contact Number',
                caseItem.respondentContactNumber,
              ),
              _buildDetailRow(
                Icons.gavel_outlined,
                'Advocate Name',
                caseItem.respondentAdvocateName,
                trailing: IconButton(
                  onPressed: caseItem.respondentAdvocateName != null
                      ? () => showAdvocateLog(false)
                      : null,
                  icon: Icon(Icons.history_rounded, size: 18),
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(),
                  tooltip: 'View Logs',
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildHearingTimeline(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    String caseId,
  ) {
    final caseHearingDates = _hearingDates
        .where((h) => h.caseId == caseId && h.rowDeleted == false)
        .toList();

    caseHearingDates.sort((a, b) {
      if (a.date == null && b.date == null) return 0;
      if (a.date == null) return 1;
      if (b.date == null) return -1;
      return b.date!.compareTo(a.date!);
    });

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.timeline_rounded,
                color: colorScheme.tertiary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                'Hearing History',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(color: colorScheme.outline.withValues(alpha: 0.8), height: 1),
          const SizedBox(height: 16),
          if (caseHearingDates.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.event_busy_outlined,
                      size: 48,
                      color: colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.5,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'No hearing dates recorded',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: caseHearingDates.length,
              itemBuilder: (context, index) {
                final hearing = caseHearingDates[index];
                final isLast = index == caseHearingDates.length - 1;

                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        width: 90,
                        padding: const EdgeInsets.only(top: 4.0, right: 12.0),
                        child: _buildHearingTimeWidget(
                          hearing.date,
                          theme,
                          colorScheme,
                        ),
                      ),
                      Column(
                        children: [
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color:
                                  (hearing.date != null &&
                                      DateTime.now().isAfter(hearing.date!))
                                  ? Colors.green.withValues(alpha: 0.15)
                                  : Colors.orange.withValues(alpha: 0.15),
                              border: Border.all(
                                color:
                                    (hearing.date != null &&
                                        DateTime.now().isAfter(hearing.date!))
                                    ? Colors.green
                                    : Colors.orange,
                                width: 2,
                              ),
                            ),
                            child: Center(
                              child: Icon(
                                hearing.date != null &&
                                        DateTime.now().isAfter(hearing.date!)
                                    ? Icons.check_rounded
                                    : Icons.pending_rounded,
                                size: 12,
                                color:
                                    (hearing.date != null &&
                                        DateTime.now().isAfter(hearing.date!))
                                    ? Colors.green
                                    : Colors.orange,
                              ),
                            ),
                          ),
                          if (!isLast)
                            Expanded(
                              child: Container(
                                width: 2,
                                color: colorScheme.outline.withValues(
                                  alpha: 0.5,
                                ),
                              ),
                            ),
                        ],
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(
                            left: 16.0,
                            right: 8.0,
                            bottom: 24.0,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  if (hearing.hearingMode != null)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colorScheme.primary.withValues(
                                          alpha: 0.1,
                                        ),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        hearing.hearingMode!,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: colorScheme.primary,
                                              fontWeight: FontWeight.bold,
                                            ),
                                      ),
                                    ),
                                  const Spacer(),
                                  _buildHearingActions(
                                    context,
                                    hearing,
                                    colorScheme,
                                  ),
                                ],
                              ),
                              if (hearing.summary != null &&
                                  hearing.summary!.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  hearing.summary!,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w500,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                              if (hearing.assignedTo != null) ...[
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.assignment_ind_outlined,
                                      size: 14,
                                      color: colorScheme.primary,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Assigned: ${_users.any((u) => u.id == hearing.assignedTo) ? _users.firstWhere((u) => u.id == hearing.assignedTo).name ?? 'N/A' : 'N/A'}',
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: colorScheme.primary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildHearingActions(
    BuildContext context,
    HearingDate hearing,
    ColorScheme colorScheme,
  ) {
    final bool isPending = _pendingHearingDateIds.contains(hearing.id);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          onPressed: isPending
              ? () => ToastService.show(
                  'Editing is restricted for this hearing date due to a pending approval request.',
                  type: ToastType.error,
                )
              : () => _handleEditHearing(hearing),
          icon: Icon(
            Icons.edit_outlined,
            size: 18,
            color: isPending ? colorScheme.outline : colorScheme.primary,
          ),
          constraints: const BoxConstraints(),
          padding: const EdgeInsets.all(8),
          visualDensity: VisualDensity.compact,
        ),
        const SizedBox(width: 8),
        IconButton(
          onPressed: isPending
              ? () => ToastService.show(
                  'Deletion is restricted for this hearing date due to a pending approval request.',
                  type: ToastType.error,
                )
              : () => _handleDeleteHearing(hearing),
          icon: Icon(
            Icons.delete_outline_rounded,
            size: 18,
            color: isPending ? colorScheme.outline : colorScheme.error,
          ),
          constraints: const BoxConstraints(),
          padding: const EdgeInsets.all(8),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  Future<void> _handleEditHearing(HearingDate hearing) async {
    if (!AppBreakpoints.isCompact(context)) {
      await showGeneralDialog(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Edit Hearing Date',
        barrierColor: Colors.black.withValues(alpha: 0.5),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (ctx, animation, secondaryAnimation) => Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: AddOrEditHearingDate(hearingDate: hearing, edit: true),
            ),
          ),
        ),
        transitionBuilder: (ctx, animation, secondaryAnimation, child) =>
            SlideTransition(
              position:
                  Tween<Offset>(
                    begin: const Offset(1, 0),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(
                      parent: animation,
                      curve: Curves.easeInOutCubic,
                    ),
                  ),
              child: child,
            ),
      );
      if (mounted) setState(() {});
      return;
    }
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) =>
          AddOrEditHearingDate(hearingDate: hearing, edit: true),
    );
    if (mounted) setState(() {});
  }

  Future<void> _handleDeleteHearing(HearingDate hearing) async {
    if (!Globals.checkInternetWithToast()) return;

    // Permissions check
    final user = Globals.userDetails;
    final bool isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;

    if (!isAdmin) {
      final permission = await userPermission('calender_hearing_date');
      if (!permission.hasCanDelete) {
        ToastService.show(
          'You do not have permission to delete hearing dates',
          type: ToastType.error,
        );
        return;
      }
    }
    if (!mounted) return;

    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Hearing Date?',
      message:
          'Are you sure you want to delete this hearing date? This action cannot be undone.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );

    if (confirmed != true || !mounted) return;

    try {
      final db = AppDatabase.instance;
      final permission = await userPermission('calender_hearing_date');
      final bool deleteNeedsApproval = permission.hasDeleteNeedsApproval;

      if (isAdmin || !deleteNeedsApproval) {
        // Direct delete
        await db
            .into(db.hearingDates)
            .insert(
              hearing.copyWith(rowDeleted: true),
              mode: InsertMode.insertOrReplace,
            );

        await LocalToCloud.syncData(
          ops: [
            SyncOp(
              tableName: 'hearing_date',
              type: SyncType.delete,
              description: 'Deleted hearing date',
              data: {'id': hearing.id},
            ),
          ],
          popOnSuccess: false,
        );

        ToastService.show(
          'Hearing date deleted successfully',
          type: ToastType.success,
        );
      } else {
        // Send for approval
        final approvalId = const Uuid().v4();
        final firmId = Globals.firmDetails?.id ?? '';

        // Get case info for description
        final caseItem = _cases.firstWhere((c) => c.id == hearing.caseId);

        final approvalOp = SyncOp(
          tableName: 'global_approval',
          type: SyncType.insert,
          description:
              'Sent hearing date delete request for approval: Case ${caseItem.caseNumber}',
          data: {
            'id': approvalId,
            'description':
                'Hearing Date Delete Request: Case ${caseItem.caseNumber}',
            'approval_type': 'Delete',
            'status': 'Pending',
            'action_by': user!.id,
            'firm_id': firmId,
            'table_name': 'hearing_date',
            'update_or_delete_row_id': hearing.id,
            'old_data': jsonEncode({
              'id': hearing.id,
              'case_id': hearing.caseId,
              'date': hearing.date?.toIso8601String(),
              'hearing_mode': hearing.hearingMode,
              'summary': hearing.summary,
              'firm_id': firmId,
            }),
          },
        );

        final recipientIds = await getApprovalRecipients(
          'calender_hearing_date',
        );

        await LocalToCloud.syncData(ops: [approvalOp], popOnSuccess: false);

        // Notify
        await LocalToCloud.syncData(
          ops: [
            SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Approval Request Notification',
              data: {
                'id': const Uuid().v4(),
                'title': 'Hearing Date Deletion Approval Required',
                'text':
                    '${user.name} requested to delete a hearing date for Case ${caseItem.caseNumber}.',
                'send_to': jsonEncode(recipientIds),
                'route_page': 'approvals',
              },
            ),
          ],
          popOnSuccess: false,
        );

        if (mounted) {
          ToastService.show(
            'Deletion request sent for approval',
            type: ToastType.success,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ToastService.show(
          'Error deleting hearing date: $e',
          type: ToastType.error,
        );
      }
    }
  }

  Widget _buildHearingTimeWidget(
    DateTime? date,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    if (date == null) {
      return Text(
        'N/A',
        style: theme.textTheme.labelSmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
        textAlign: TextAlign.right,
      );
    }

    final months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final month = months[date.month - 1];
    final day = date.day.toString().padLeft(2, '0');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          '$day $month',
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurface,
          ),
        ),
        Text(
          '${date.year}',
          style: theme.textTheme.labelSmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  void _showAddCaseDrawer() {
    if (!AppBreakpoints.isCompact(context)) {
      showGeneralDialog(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Dismiss',
        barrierColor: Colors.black.withValues(alpha: 0.5),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (ctx, animation, secondaryAnimation) => Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: AddNewCase(onCreated: () => Navigator.pop(ctx)),
            ),
          ),
        ),
        transitionBuilder: (ctx, animation, secondaryAnimation, child) =>
            SlideTransition(
              position:
                  Tween<Offset>(
                    begin: const Offset(1, 0),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(
                      parent: animation,
                      curve: Curves.easeInOutCubic,
                    ),
                  ),
              child: child,
            ),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (context) => SizedBox(
        height: double.infinity,
        child: AddNewCase(
          onCreated: () {
            Navigator.pop(context);
          },
        ),
      ),
    );
  }

  // ─── Build ───

  /// Below the list of a large firm: older cases are fetched from the server
  /// page by page.
  Widget _buildLoadOlderFooter(
    ColorScheme colorScheme,
    TextTheme textTheme, {
    bool empty = false,
  }) {
    if (!_listSync.ready) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(20, empty ? 40 : 4, 20, 8),
      child: Column(
        children: [
          Text(
            empty
                ? 'No matching cases among the ones loaded on this device.'
                : 'Older cases are loaded on demand.',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 8),
          _listSync.loadingOlder
              ? const Padding(
                  padding: EdgeInsets.all(8),
                  child: CircularProgressIndicator(),
                )
              : OutlinedButton.icon(
                  onPressed: () async {
                    final ok = await _listSync.loadOlder();
                    if (!mounted) return;
                    if (!ok) {
                      ToastService.show(
                        'Could not load older cases. Check your internet connection.',
                        type: ToastType.error,
                      );
                      return;
                    }
                    setState(() => _displayLimit += _pageSize);
                  },
                  icon: const Icon(Icons.history),
                  label: const Text('Load older cases'),
                ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PopScope(
      canPop: false,
      child: PhoneScaffold(
        backgroundColor: colorScheme.surface,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: colorScheme.surface,
          elevation: 0,
          centerTitle: false,
          title: Text(
            'Cases',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
        body: StreamBuilder<Map<String, dynamic>>(
          stream: _casesDataStream,
          builder: (context, snapshot) {
            final data = snapshot.data;
            final allCases = (data?['cases'] as List<Case>?) ?? [];

            // Permission-filtered cases for stats
            final currentUserId = Globals.userDetails?.id;
            final isAdmin =
                Globals.userDetails?.admin == true ||
                Globals.userDetails?.adminAdvocate == true ||
                Globals.userDetails?.designationId == null;
            final canViewAll =
                isAdmin || (_casePermission?.hasCanViewAll ?? false);

            // Build hierarchy-aware visible user IDs for stats
            final Set<String> visibleUserIds = {};
            if (currentUserId != null && !canViewAll) {
              visibleUserIds.add(currentUserId);
              visibleUserIds.addAll(_getAllSubordinateIds(currentUserId));
            }

            final permissionFilteredCases = canViewAll
                ? allCases
                : allCases.where((caseItem) {
                    if (currentUserId == null) return false;
                    final isApplicantAdvocate = visibleUserIds.contains(
                      caseItem.applicantAdvocateId,
                    );
                    final isRespondentAdvocate = visibleUserIds.contains(
                      caseItem.respondentAdvocateId,
                    );
                    return isApplicantAdvocate || isRespondentAdvocate;
                  }).toList();

            // A large firm has only part of its cases on the device: the
            // totals come from the server (local ones only while offline).
            final serverCounts = _listSync.serverCounts;
            final totalCount =
                serverCounts?.total ?? permissionFilteredCases.length;
            final ongoingCount =
                serverCounts?.ongoing ??
                permissionFilteredCases
                    .where((c) => c.caseStatus != 'Closed')
                    .length;
            final closedCount =
                serverCounts?.closed ??
                permissionFilteredCases
                    .where((c) => c.caseStatus == 'Closed')
                    .length;

            // UI-filtered cases for display
            final filteredCases = _filterCases(allCases);

            return ListView(
              padding: const EdgeInsets.fromLTRB(0, 10, 0, 80),
              children: [
                // Search Bar
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: CustomTextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    hintText: 'Search cases...',
                    showLeadingIcon: true,
                    leadingIcon: CupertinoIcons.search,
                    fillColor: colorScheme.primary.withValues(alpha: 0.05),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(height: 20),

                // Statistics Cards
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: StatCard(
                          label: 'All Cases',
                          count: '$totalCount',
                          color: colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: StatCard(
                          label: 'Ongoing',
                          count: '$ongoingCount',
                          color: Colors.orange,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: StatCard(
                          label: 'Closed',
                          count: '$closedCount',
                          color: Colors.green,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // Filter Chips
                SizedBox(
                  height: 40,
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    scrollDirection: Axis.horizontal,
                    itemCount: _filters.length,
                    itemBuilder: (context, index) {
                      final filter = _filters[index];
                      return FilterChipWidget(
                        label: filter,
                        isSelected: _selectedFilter == filter,
                        onTap: () {
                          setState(() => _selectFilter(filter));
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 24),

                // Cases List
                if (filteredCases.isEmpty && _listSync.searching)
                  const Padding(
                    padding: EdgeInsets.only(top: 40),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (filteredCases.isEmpty && !_listSync.isComplete)
                  _buildLoadOlderFooter(colorScheme, textTheme, empty: true)
                else if (filteredCases.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.gavel_rounded,
                            size: 48,
                            color: colorScheme.primary.withValues(alpha: 0.3),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No cases found',
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.primary.withValues(alpha: 0.3),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      children: filteredCases.take(_displayLimit).map((
                        caseItem,
                      ) {
                        final names = _getCaseNames(caseItem);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: GestureDetector(
                            onTap: () => _handleCaseTap(caseItem.id),
                            child: CaseCard(
                              court: caseItem.court,
                              highCourt: caseItem.highCourt,
                              bench: caseItem.bench,
                              tribunal: caseItem.tribunal,
                              subBench: caseItem.subBench,
                              tribunalLocation: caseItem.tribunalLocation,
                              applicantName: names['applicant'],
                              respondentName: names['respondent'],
                              courtProceeding: caseItem.courtProceeding,
                              caseType: names['caseType'],
                              courtComplex: names['courtComplex'],
                              courtNumber: caseItem.courtNumber,
                              advocateName: names['advocate'],
                              caseNumber: caseItem.caseNumber,
                              diaryNo: caseItem.diaryNo,
                              clientName:
                                  names['applicant'] ??
                                  names['respondent'] ??
                                  'N/A',
                              hearingDate: _getLatestHearingDate(caseItem.id),
                              status: caseItem.caseStatus ?? 'N/A',
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                if (filteredCases.length > _displayLimit)
                  Center(
                    child: TextButton.icon(
                      onPressed: () =>
                          setState(() => _displayLimit += _pageSize),
                      icon: const Icon(Icons.expand_more),
                      label: Text(
                        'Show more (${filteredCases.length - _displayLimit} more)',
                      ),
                    ),
                  )
                else if (filteredCases.isNotEmpty && !_listSync.isComplete)
                  _buildLoadOlderFooter(colorScheme, textTheme),
              ],
            );
          },
        ),
        floatingActionButton: AnimatedScale(
          scale: MediaQuery.of(context).viewInsets.bottom > 100 ? 0.0 : 1.0,
          duration: const Duration(milliseconds: 250),
          curve: Curves.fastOutSlowIn,
          child: _canCreateCase
              ? FloatingActionButton.extended(
                  onPressed: () {
                    if (!Globals.checkInternetWithToast()) return;
                    _showAddCaseDrawer();
                  },
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.onPrimary,
                  icon: const Icon(Icons.add),
                  label: const Text('New Case'),
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}
