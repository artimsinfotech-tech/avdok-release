import '../Common/calendar_range_loader.dart';
import 'dart:async';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:drift/drift.dart' hide Column;
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../../../services/supabase_ref_fetch_service.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/home_tab_request.dart';

import '../Common/add_or_edit_hearing_date.dart';
import '../Common/hearing_date_card.dart';
import '../Common/add_or_edit_appointment.dart';
import '../Common/appointment_card.dart';
import '../Common/appointment_access.dart';
import '../Common/calendar_holiday_widgets.dart';
import '../../../../services/holiday_service.dart';

class CalendarWeb extends StatefulWidget {
  const CalendarWeb({super.key});

  @override
  State<CalendarWeb> createState() => _CalendarWebState();
}

class _CalendarWebState extends State<CalendarWeb>
    with TickerProviderStateMixin {
  late TabController _tabController;
  late DateTime _selectedDate;
  late DateTime _displayedMonth;
  final _rangeLoader = CalendarRangeLoader();

  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _overlayEntry;

  // Data streams
  List<HearingDate> _hearingDates = [];
  List<Case> _cases = [];
  List<Client> _clients = [];
  List<AppUser> _users = [];
  // ── Court reference data (fetched straight from Supabase) ────────────────
  //
  /// Names of case types the cases refer to by id (most store the name
  /// itself). Resolved per id, never by downloading the whole table.
  Map<String, String> get _caseTypeNameById =>
      SupabaseRefFetchService.caseTypeNameById.value;

  void _onCaseTypeNames() {
    if (mounted) setState(() {});
  }

  List<Appointment> _appointments = [];
  List<AppointmentAccessData> _appointmentAccessList = [];
  List<Appointment>? _filteredAppointmentsCache;
  Map<DateTime, int> _appointmentCountsByDate = {};
  Timer? _appointmentsUpdateTimer;

  Map<String, String> _holidayNameByDate = {};
  StreamSubscription? _holidaySub;

  /// Holiday name for [date] (purple on the calendar), or null.
  String? _holidayFor(DateTime date) =>
      _holidayNameByDate[HolidayService.dateKey(date)];

  StreamSubscription? _hearingDatesSub;
  StreamSubscription? _casesSub;
  StreamSubscription? _clientsSub;
  StreamSubscription? _usersSub;
  StreamSubscription? _appointmentsSub;
  StreamSubscription? _appointmentAccessSub;
  StreamSubscription? _permissionSub;
  StreamSubscription? _hearingPermissionSub;
  StreamSubscription? _appointmentPermissionSub;

  // Permission state
  bool _isAdmin = false;
  bool _canViewAllCases = false;
  bool _canViewHearings = false;
  bool _canViewAppointments = false;
  bool _canCreateHearings = false;
  bool _canCreateAppointments = false;
  bool _isAppointmentTabSelected = false;
  int _currentTabLength = 2;

  /// Set when the calendar was opened from a hearing / appointment
  /// notification. Keeps that sub-tab selected (instead of auto-switching to
  /// whichever has events) until the user picks a date themselves.
  CalendarFocusRequest? _focus;

  @override
  void initState() {
    super.initState();
    final now = DateUtils.dateOnly(DateTime.now());
    _selectedDate = now;
    _displayedMonth = DateTime(now.year, now.month);
    // Initialize admin status
    _isAdmin = Globals.userDetails?.admin == true;
    _canViewAllCases = _isAdmin;
    _canViewHearings = _isAdmin;
    _canViewAppointments = _isAdmin;
    _canCreateHearings = _isAdmin;
    _canCreateAppointments = _isAdmin;

    int initialLength = 0;
    if (_canViewHearings) initialLength++;
    if (_canViewAppointments) initialLength++;
    if (initialLength == 0) initialLength = 1;
    _currentTabLength = initialLength;

    _tabController = TabController(length: _currentTabLength, vsync: this);

    // Add tab controller listener
    _tabController.addListener(() {
      if (mounted) {
        setState(() {
          // If only appointments tab exists (no hearings permission), index 0 is appointments
          // If both tabs exist, index 1 is appointments
          if (_canViewHearings && _canViewAppointments) {
            _isAppointmentTabSelected = _tabController.index == 1;
          } else if (_canViewAppointments) {
            _isAppointmentTabSelected = _tabController.index == 0;
          } else {
            _isAppointmentTabSelected = false;
          }
        });
      }
    });

    // Setup all streams
    _setupPermissionStream();
    _setupHearingPermissionStream();
    _setupAppointmentPermissionStream();
    _setupHearingDatesStream();
    _holidaySub = HolidayService.streamHolidayNamesByDate().listen((map) {
      if (mounted) setState(() => _holidayNameByDate = map);
    });
    _setupCasesStream();
    _setupClientsStream();
    _setupUsersStream();
    SupabaseRefFetchService.caseTypeNameById.addListener(_onCaseTypeNames);
    SupabaseRefFetchService.watchCaseTypeNames();
    _setupAppointmentsStream();
    _setupAppointmentAccessStream();
    selectedTabId.addListener(_onTabChanged);
    CalendarFocusRequest.pending.addListener(_onFocusRequest);
    // A notification may have been tapped before the calendar was built.
    _onFocusRequest();
  }

  void _onFocusRequest() {
    final request = CalendarFocusRequest.pending.value;
    if (request == null || !mounted) return;
    CalendarFocusRequest.consume(request);
    final date = DateUtils.dateOnly(request.date ?? DateTime.now());
    setState(() {
      _focus = request;
      _selectedDate = date;
      _displayedMonth = DateTime(date.year, date.month);
    });
    _selectFocusedSubTab();
  }

  /// Selects the Hearings / Appointments sub-tab the active [_focus] asked for.
  /// Hearings is index 0 whenever visible; Appointments is index 1 when both
  /// are visible, otherwise index 0.
  void _selectFocusedSubTab() {
    final focus = _focus;
    if (focus == null) return;
    int? index;
    if (focus.openAppointmentsTab && _canViewAppointments) {
      index = _canViewHearings ? 1 : 0;
    } else if (focus.openHearingsTab && _canViewHearings) {
      index = 0;
    }
    if (index != null &&
        index < _tabController.length &&
        _tabController.index != index) {
      _tabController.animateTo(index);
    }
    setState(_updateAppointmentTabState);
  }

  void _onTabChanged() {
    if (selectedTabId.value == 'calendar') {
      final now = DateUtils.dateOnly(DateTime.now());
      setState(() {
        _selectedDate = now;
        _displayedMonth = DateTime(now.year, now.month);
      });
    }
  }

  @override
  void dispose() {
    SupabaseRefFetchService.caseTypeNameById.removeListener(_onCaseTypeNames);
    selectedTabId.removeListener(_onTabChanged);
    CalendarFocusRequest.pending.removeListener(_onFocusRequest);
    _tabController.dispose();
    _hideMenu();
    _permissionSub?.cancel();
    _hearingPermissionSub?.cancel();
    _appointmentPermissionSub?.cancel();
    _holidaySub?.cancel();
    _hearingDatesSub?.cancel();
    _casesSub?.cancel();
    _clientsSub?.cancel();
    _usersSub?.cancel();
    _appointmentsSub?.cancel();
    _appointmentAccessSub?.cancel();
    _appointmentsUpdateTimer?.cancel();
    super.dispose();
  }

  void _updateAppointmentTabState() {
    if (_canViewHearings && _canViewAppointments) {
      _isAppointmentTabSelected = _tabController.index == 1;
    } else if (_canViewAppointments) {
      _isAppointmentTabSelected = _tabController.index == 0;
    } else {
      _isAppointmentTabSelected = false;
    }
  }

  void _switchToAppropriateTab(DateTime date) {
    if (!_canViewHearings && !_canViewAppointments) return;
    // Opened from a notification: stay on the sub-tab it pointed at.
    final focus = _focus;
    if (focus != null &&
        ((focus.openAppointmentsTab && _canViewAppointments) ||
            (focus.openHearingsTab && _canViewHearings))) {
      return;
    }

    final hasHearings = _getHearingsCountForDate(date) > 0;
    final hasAppointments = _getAppointmentsCountForDate(date) > 0;

    // If both tabs are available
    if (_canViewHearings && _canViewAppointments) {
      if (hasHearings && !hasAppointments) {
        // Only hearings - switch to hearings tab (index 0)
        if (_tabController.index != 0) {
          _tabController.animateTo(0);
        }
      } else if (hasAppointments && !hasHearings) {
        // Only appointments - switch to appointments tab (index 1)
        if (_tabController.index != 1) {
          _tabController.animateTo(1);
        }
      }
      // If both have events or both are empty, keep current tab
    } else if (_canViewAppointments) {
      // Only appointments tab exists
      if (_tabController.index != 0) {
        _tabController.animateTo(0);
      }
    } else if (_canViewHearings) {
      // Only hearings tab exists
      if (_tabController.index != 0) {
        _tabController.animateTo(0);
      }
    }
  }

  void _toggleMenu() {
    if (_overlayEntry == null) {
      _showMenu();
    } else {
      _hideMenu();
    }
  }

  void _showMenu() {
    setState(() {
      _overlayEntry = OverlayEntry(
        builder: (context) => Stack(
          children: [
            GestureDetector(
              onTap: _hideMenu,
              behavior: HitTestBehavior.opaque,
              child: const SizedBox.expand(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: Colors.transparent),
                ),
              ),
            ),
            Positioned(
              width: 200,
              child: CompositedTransformFollower(
                link: _layerLink,
                showWhenUnlinked: false,
                targetAnchor: Alignment.bottomRight,
                followerAnchor: Alignment.topRight,
                offset: const Offset(0, 8),
                child: Material(
                  color: Colors.transparent,
                  child: _buildMenuCard(context),
                ),
              ),
            ),
          ],
        ),
      );
    });

    Overlay.of(context).insert(_overlayEntry!);
  }

  void _hideMenu() {
    if (_overlayEntry != null) {
      _overlayEntry?.remove();
      _overlayEntry = null;
      if (mounted) {
        setState(() {});
      }
    }
  }

  void _openHearingDateDrawer(BuildContext context) {
    final GlobalKey<AddOrEditHearingDateState> hearingDateKey = GlobalKey();

    if (AppBreakpoints.isCompact(context)) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) => AddOrEditHearingDate(
          key: hearingDateKey,
          onCreated: () {
            if (sheetContext.mounted) Navigator.pop(sheetContext);
            if (mounted) setState(() {});
          },
        ),
      );
      return;
    }
    showGeneralDialog(
      context: context,
      barrierLabel: 'Add Hearing Date',
      barrierDismissible: false, // Disable automatic dismissal
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: () async {
                  // Try to pop - PopScope will handle the change check
                  final canPop = await hearingDateKey.currentState?.canPop();
                  if (canPop == true || canPop == null) {
                    if (dialogContext.mounted) {
                      Navigator.pop(dialogContext);
                    }
                  }
                },
                child: Container(color: Colors.transparent),
              ),
            ),
            SlideTransition(
              position:
                  Tween<Offset>(
                    begin: const Offset(1, 0),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(parent: animation, curve: Curves.easeInOut),
                  ),
              child: AddOrEditHearingDate(
                key: hearingDateKey,
                onCreated: () {
                  Navigator.pop(dialogContext);
                  setState(() {}); // Refresh the calendar
                },
              ),
            ),
          ],
        );
      },
    );
  }

  void _openAppointmentDrawer(BuildContext context) {
    final GlobalKey<AddOrEditAppointmentState> appointmentKey = GlobalKey();

    if (AppBreakpoints.isCompact(context)) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) => AddOrEditAppointment(
          key: appointmentKey,
          onCreated: () {
            if (sheetContext.mounted) Navigator.pop(sheetContext);
            if (mounted) setState(() {});
          },
        ),
      );
      return;
    }
    showGeneralDialog(
      context: context,
      barrierLabel: 'Add Appointment',
      barrierDismissible: false, // Disable automatic dismissal
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: () async {
                  // Try to pop - PopScope will handle the change check
                  final canPop = await appointmentKey.currentState?.canPop();
                  if (canPop == true || canPop == null) {
                    if (dialogContext.mounted) {
                      Navigator.pop(dialogContext);
                    }
                  }
                },
                child: Container(color: Colors.transparent),
              ),
            ),
            SlideTransition(
              position:
                  Tween<Offset>(
                    begin: const Offset(1, 0),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(parent: animation, curve: Curves.easeInOut),
                  ),
              child: AddOrEditAppointment(
                key: appointmentKey,
                onCreated: () {
                  Navigator.pop(dialogContext);
                  setState(() {}); // Refresh the calendar
                },
              ),
            ),
          ],
        );
      },
    );
  }

  void _openAppointmentAccessDrawer(
    BuildContext context,
    String appointmentId,
  ) {
    final GlobalKey<AppointmentAccessState> accessKey = GlobalKey();

    if (!AppBreakpoints.isCompact(context)) {
      showGeneralDialog(
        context: context,
        barrierLabel: 'Appointment Access',
        barrierDismissible: false,
        barrierColor: Colors.black.withValues(alpha: 0.5),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (dialogContext, animation, secondaryAnimation) {
          return Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () async {
                    final canPop = await accessKey.currentState?.canPop();
                    if (canPop == true || canPop == null) {
                      if (dialogContext.mounted) {
                        Navigator.pop(dialogContext);
                      }
                    }
                  },
                  child: Container(color: Colors.transparent),
                ),
              ),
              SlideTransition(
                position:
                    Tween<Offset>(
                      begin: const Offset(1, 0),
                      end: Offset.zero,
                    ).animate(
                      CurvedAnimation(
                        parent: animation,
                        curve: Curves.easeInOut,
                      ),
                    ),
                child: AppointmentAccess(
                  key: accessKey,
                  appointmentId: appointmentId,
                  onSave: () {
                    Navigator.pop(dialogContext);
                    setState(() {}); // Refresh the calendar
                  },
                ),
              ),
            ],
          );
        },
      );
    } else {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) {
          return AppointmentAccess(
            key: accessKey,
            appointmentId: appointmentId,
            onSave: () {
              Navigator.pop(sheetContext);
              setState(() {}); // Refresh the calendar
            },
          );
        },
      );
    }
  }

  Widget _buildMenuCard(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_canCreateAppointments)
            _buildMenuCardItem(
              context: context,
              icon: Icons.event_note_rounded,
              label: 'New Appointment',
              onTap: () {
                _hideMenu();
                _openAppointmentDrawer(context);
              },
            ),
          if (_canCreateAppointments && _canCreateHearings)
            Divider(
              height: 1,
              color: colorScheme.outline.withValues(alpha: 0.6),
            ),
          if (_canCreateHearings)
            _buildMenuCardItem(
              context: context,
              icon: Icons.gavel_rounded,
              label: 'New Hearing Date',
              onTap: () {
                _hideMenu();
                _openHearingDateDrawer(context);
              },
            ),
        ],
      ),
    );
  }

  Widget _buildMenuCardItem({
    required BuildContext context,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      mouseCursor: SystemMouseCursors.click,
      borderRadius: BorderRadius.circular(12),
      hoverColor: colorScheme.outline.withValues(alpha: 1),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: colorScheme.primary),
            const SizedBox(width: 12),
            Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
                color: colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _setupPermissionStream() {
    _permissionSub?.cancel();
    _permissionSub = watchUserPermission('cases').listen((perm) {
      if (mounted) {
        setState(() {
          _canViewAllCases = _isAdmin || perm.hasCanViewAll;
        });
      }
    });
  }

  void _setupHearingPermissionStream() {
    _hearingPermissionSub?.cancel();
    _hearingPermissionSub = watchUserPermission('calender_hearing_date').listen(
      (perm) {
        if (mounted) {
          setState(() {
            _canViewHearings = _isAdmin || perm.hasCanView;
            _canCreateHearings = _isAdmin || perm.hasCanCreate;
            _updateTabController();
            _updateAppointmentTabState();
          });
        }
      },
    );
  }

  void _setupAppointmentPermissionStream() {
    _appointmentPermissionSub?.cancel();
    _appointmentPermissionSub = watchUserPermission('calender_appointments')
        .listen((perm) {
          if (mounted) {
            setState(() {
              _canViewAppointments = _isAdmin || perm.hasCanView;
              _canCreateAppointments = _isAdmin || perm.hasCanCreate;
              _updateTabController();
              _updateAppointmentTabState();
            });
          }
        });
  }

  void _updateTabController() {
    int newLength = 0;
    if (_canViewHearings) newLength++;
    if (_canViewAppointments) newLength++;
    if (newLength == 0) newLength = 1;

    if (_currentTabLength != newLength) {
      final oldIndex = _tabController.index;
      _tabController.dispose();
      _tabController = TabController(
        length: newLength,
        vsync: this,
        initialIndex: oldIndex < newLength ? oldIndex : 0,
      );
      _tabController.addListener(() {
        if (mounted) {
          setState(() {
            if (_canViewHearings && _canViewAppointments) {
              _isAppointmentTabSelected = _tabController.index == 1;
            } else if (_canViewAppointments) {
              _isAppointmentTabSelected = _tabController.index == 0;
            } else {
              _isAppointmentTabSelected = false;
            }
          });
        }
      });
      _currentTabLength = newLength;
      if (_focus != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _selectFocusedSubTab();
        });
      }
    }
  }

  void _setupHearingDatesStream() {
    _hearingDatesSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.hearingDates)
      ..where((t) => t.rowDeleted.equals(false));

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    _hearingDatesSub = query.watch().listen((hearingDates) {
      if (mounted) {
        setState(() {
          _hearingDates = hearingDates;
          // Auto-switch tab on initial load for today's date
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _switchToAppropriateTab(_selectedDate);
            }
          });
        });
      }
    });
  }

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
      }
    });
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
      }
    });
  }

  void _setupAppointmentsStream() {
    _appointmentsSub?.cancel();
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    final query = db.select(db.appointments)
      ..where((t) => t.rowDeleted.equals(false))
      ..orderBy([(t) => OrderingTerm.asc(t.fromTime)]);

    if (firmId != null) {
      query.where((t) => t.firmId.equals(firmId));
    }

    _appointmentsSub = query.watch().listen((appointments) {
      // Drift emits after each row written during a sync. Render the latest
      // snapshot once per burst instead of rebuilding the calendar per row.
      _appointmentsUpdateTimer?.cancel();
      _appointmentsUpdateTimer = Timer(const Duration(milliseconds: 80), () {
        if (!mounted) return;
        setState(() {
          _appointments = appointments;
          _filteredAppointmentsCache = null;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _switchToAppropriateTab(_selectedDate);
        });
      });
    });
  }

  void _setupAppointmentAccessStream() {
    _appointmentAccessSub?.cancel();
    final db = AppDatabase.instance;

    final query = db.select(db.appointmentAccess)
      ..where((t) => t.rowDeleted.equals(false));

    _appointmentAccessSub = query.watch().listen((accessList) {
      if (mounted) {
        setState(() {
          _appointmentAccessList = accessList;
          _filteredAppointmentsCache = null;
        });
      }
    });
  }

  /// Get case names similar to cases_web.dart
  Map<String, String?> _getCaseNames(Case caseItem) {
    final courtProceeding = caseItem.courtProceeding;
    String? applicantName;
    String? respondentName;
    String? courtComplexName;
    String? caseTypeName;
    String? advocateName;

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
    } else {
      applicantName = caseItem.applicantName;
      respondentName = caseItem.respondentName;
    }

    // Get court complex name directly from caseItem.courtComplex
    courtComplexName = caseItem.courtComplex;

    // Get case type name
    caseTypeName = caseItem.caseType;
    if (caseItem.caseType != null &&
        _caseTypeNameById.containsKey(caseItem.caseType)) {
      caseTypeName = _caseTypeNameById[caseItem.caseType];
    }

    // Get advocate name
    if (caseItem.applicantAdvocateId != null) {
      final advocate = _users
          .where((u) => u.id == caseItem.applicantAdvocateId)
          .firstOrNull;
      advocateName = advocate?.name;
    } else if (caseItem.respondentAdvocateId != null) {
      final advocate = _users
          .where((u) => u.id == caseItem.respondentAdvocateId)
          .firstOrNull;
      advocateName = advocate?.name;
    }

    return {
      'applicant': applicantName,
      'respondent': respondentName,
      'courtComplex': courtComplexName,
      'caseType': caseTypeName,
      'advocate': advocateName,
    };
  }

  /// Get assigned advocate name
  String? _getAssignedAdvocateName(String? userId) {
    if (userId == null) return null;
    final user = _users.where((u) => u.id == userId).firstOrNull;
    return user?.name;
  }

  /// Get hearings count for a specific date (with permission filtering)
  int _getHearingsCountForDate(DateTime date) {
    final filteredHearings = _getFilteredHearings();
    final dateOnly = DateTime(date.year, date.month, date.day);
    return filteredHearings.where((hd) {
      if (hd.date == null) return false;
      final hdDateOnly = DateTime(hd.date!.year, hd.date!.month, hd.date!.day);
      return hdDateOnly.isAtSameMomentAs(dateOnly);
    }).length;
  }

  /// Get hearings for a specific date (with permission filtering)
  List<HearingDate> _getHearingsForDate(DateTime date) {
    final filteredHearings = _getFilteredHearings();
    final dateOnly = DateTime(date.year, date.month, date.day);
    return filteredHearings.where((hd) {
      if (hd.date == null) return false;
      final hdDateOnly = DateTime(hd.date!.year, hd.date!.month, hd.date!.day);
      return hdDateOnly.isAtSameMomentAs(dateOnly);
    }).toList();
  }

  /// Filter hearings based on user permissions
  List<HearingDate> _getFilteredHearings() {
    final currentUserId = Globals.userDetails?.id;

    // If admin or can_view_all, show all hearings
    if (_canViewAllCases) {
      return _hearingDates;
    }

    // Otherwise, filter by permissions
    return _hearingDates.where((hearing) {
      // Find the case for this hearing
      final caseItem = _cases.firstWhere(
        (c) => c.id == hearing.caseId,
        orElse: () =>
            Case(id: '', createdAt: DateTime.now(), rowDeleted: false),
      );

      // If case not found, don't show the hearing
      if (caseItem.id.isEmpty) return false;

      // Check if user is the advocate for this case
      final isApplicantAdvocate = caseItem.applicantAdvocateId == currentUserId;
      final isRespondentAdvocate =
          caseItem.respondentAdvocateId == currentUserId;

      // Check if hearing is assigned to this user
      final isAssignedToUser = hearing.assignedTo == currentUserId;

      // Show hearing if user is advocate for the case OR hearing is assigned to them
      return isApplicantAdvocate || isRespondentAdvocate || isAssignedToUser;
    }).toList();
  }

  /// Get appointments count for a specific date (with access filtering)
  int _getAppointmentsCountForDate(DateTime date) {
    _getFilteredAppointments();
    return _appointmentCountsByDate[DateUtils.dateOnly(date)] ?? 0;
  }

  /// Filter appointments based on user permissions and access grants
  List<Appointment> _getFilteredAppointments() {
    final cached = _filteredAppointmentsCache;
    if (cached != null) return cached;

    final currentUserId = Globals.userDetails?.id;
    final accessibleOwnerIds = _appointmentAccessList
        .where((access) => access.accessGivenTo == currentUserId)
        .map((access) => access.ownerId)
        .toSet();
    final filtered = currentUserId == null
        ? <Appointment>[]
        : _isAdmin
        ? _appointments
        : _appointments.where((appointment) {
            return appointment.appointmentFor == currentUserId ||
                accessibleOwnerIds.contains(appointment.appointmentFor);
          }).toList();

    final counts = <DateTime, int>{};
    for (final appointment in filtered) {
      final date = appointment.appointmentDate;
      if (date == null) continue;
      final day = DateUtils.dateOnly(date);
      counts.update(day, (count) => count + 1, ifAbsent: () => 1);
    }
    _appointmentCountsByDate = counts;
    return _filteredAppointmentsCache = filtered;
  }

  String _getMonth(int month) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return months[month - 1];
  }

  @override
  Widget build(BuildContext context) {
    _rangeLoader.ensureMonthOf(_displayedMonth);
    _rangeLoader.ensureMonthOf(_selectedDate);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.event_available_rounded,
                    size: 28,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Calendar',
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                      letterSpacing: -0.5,
                    ),
                  ),
                ],
              ),
              if (_canCreateHearings || _canCreateAppointments)
                CompositedTransformTarget(
                  link: _layerLink,
                  child: ElevatedButton.icon(
                    onPressed: _toggleMenu,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorScheme.primary,
                      foregroundColor: colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 16,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.add, size: 20),
                    label: const Text(
                      'New',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),

          // Main Layout
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left: Month Calendar
                Expanded(flex: 4, child: _buildMonthCalendar(theme)),
                const SizedBox(width: 28),
                // Right: Details, Cards, and Tabs
                Expanded(
                  flex: 6,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Top Stats Cards
                      Row(
                        children: [
                          if (_canViewHearings)
                            Expanded(
                              child: _buildStatCard(
                                theme: theme,
                                icon: Icons.gavel_rounded,
                                iconColor: Colors.white,
                                backgroundColor: colorScheme.tertiary,
                                count: _getHearingsCountForDate(
                                  _selectedDate,
                                ).toString().padLeft(2, '0'),
                                label: 'Hearings',
                                countColor: Colors.white,
                                labelColor: Colors.white,
                                borderColor: Colors.transparent,
                              ),
                            ),
                          if (_canViewHearings && _canViewAppointments)
                            const SizedBox(width: 16),
                          if (_canViewAppointments)
                            Expanded(
                              child: _buildStatCard(
                                theme: theme,
                                icon: Icons.event_note_rounded,
                                iconColor: colorScheme.primary,
                                backgroundColor: colorScheme.outline.withValues(
                                  alpha: 0.4,
                                ),
                                count: _getAppointmentsCountForDate(
                                  _selectedDate,
                                ).toString().padLeft(2, '0'),
                                label: 'Appointments',
                                countColor: colorScheme.onSurface,
                                labelColor: colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                                borderColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      // Tabs
                      if (_canViewHearings || _canViewAppointments)
                        Row(
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: TabBar(
                                  controller: _tabController,
                                  isScrollable: true,
                                  tabAlignment: TabAlignment.start,
                                  indicatorSize: TabBarIndicatorSize.label,
                                  dividerColor: Colors.transparent,
                                  labelColor: theme.colorScheme.primary,
                                  unselectedLabelColor: theme
                                      .colorScheme
                                      .onSurface
                                      .withValues(alpha: 0.6),
                                  labelStyle: theme.textTheme.labelLarge
                                      ?.copyWith(fontWeight: FontWeight.bold),
                                  unselectedLabelStyle: theme
                                      .textTheme
                                      .labelLarge
                                      ?.copyWith(fontWeight: FontWeight.w500),
                                  indicatorColor: theme.colorScheme.primary,
                                  indicatorWeight: 3,
                                  padding: EdgeInsets.zero,
                                  overlayColor: WidgetStateProperty.all(
                                    Colors.transparent,
                                  ),
                                  labelPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  tabs: [
                                    if (_canViewHearings)
                                      const Tab(text: 'Hearings'),
                                    if (_canViewAppointments)
                                      const Tab(text: 'Appointments'),
                                  ],
                                ),
                              ),
                            ),
                            if (_canViewAppointments &&
                                _isAppointmentTabSelected)
                              ElevatedButton.icon(
                                onPressed: () {
                                  _openAppointmentAccessDrawer(context, '');
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: colorScheme.primary,
                                  foregroundColor: colorScheme.onPrimary,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.security_rounded,
                                  size: 18,
                                ),
                                label: const Text(
                                  'Appointment Access',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ),
                          ],
                        ),
                      const SizedBox(height: 16),
                      // Tab Content
                      if (_canViewHearings || _canViewAppointments)
                        Expanded(
                          child: TabBarView(
                            controller: _tabController,
                            physics: const NeverScrollableScrollPhysics(),
                            children: [
                              if (_canViewHearings)
                                _buildCasesTabContent(context),
                              if (_canViewAppointments)
                                _buildAppointmentsTabContent(context),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatCard({
    required ThemeData theme,
    required IconData icon,
    required Color iconColor,
    required Color backgroundColor,
    required String count,
    required String label,
    required Color countColor,
    required Color labelColor,
    required Color borderColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Icon(icon, color: iconColor, size: 24),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                count,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: countColor,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: labelColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMonthCalendar(ThemeData theme) {
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final firstDayOfMonth = DateTime(
      _displayedMonth.year,
      _displayedMonth.month,
      1,
    );
    final daysInMonth = DateUtils.getDaysInMonth(
      _displayedMonth.year,
      _displayedMonth.month,
    );

    final firstWeekday = firstDayOfMonth.weekday;

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withValues(alpha: 0.04),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${_getMonth(_displayedMonth.month)} ${_displayedMonth.year}',
                style: textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () {
                      setState(() {
                        _displayedMonth = DateTime(
                          _displayedMonth.year,
                          _displayedMonth.month - 1,
                        );
                      });
                    },
                  ),
                  IconButton(
                    onPressed: () {
                      setState(() {
                        _focus = null;
                        final now = DateUtils.dateOnly(DateTime.now());
                        _selectedDate = now;
                        _displayedMonth = DateTime(now.year, now.month);
                      });
                    },
                    icon: Icon(Icons.today_rounded, color: colorScheme.primary),
                    tooltip: 'Today',
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () {
                      setState(() {
                        _displayedMonth = DateTime(
                          _displayedMonth.year,
                          _displayedMonth.month + 1,
                        );
                      });
                    },
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 18),
          // Legend Card
          Row(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              if (_canViewHearings) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: Colors.red,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'Hearing',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.7),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (_canViewAppointments) const SizedBox(width: 20),
              ],
              if (_canViewAppointments) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: Colors.green,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'Appointment',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.7),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
              if (_canViewHearings || _canViewAppointments)
                const SizedBox(width: 20),
              const HolidayLegendItem(),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            children: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
                .map(
                  (e) => Expanded(
                    child: Center(
                      child: Text(
                        e,
                        style: textTheme.labelLarge?.copyWith(
                          color: colorScheme.onSurface.withValues(alpha: 0.6),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                // Determine a nice aspect ratio to fill the space
                final availableHeight = constraints.maxHeight;
                final availableWidth = constraints.maxWidth;
                final cellWidth = availableWidth / 7;
                final numRows = ((daysInMonth + firstWeekday - 1) / 7).ceil();
                final cellHeight = availableHeight / numRows;
                final childAspectRatio = cellWidth / cellHeight;

                return GridView.builder(
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: childAspectRatio.clamp(0.5, 2.0),
                  ),
                  itemCount: daysInMonth + (firstWeekday - 1),
                  itemBuilder: (context, index) {
                    if (index < firstWeekday - 1) return const SizedBox();
                    final day = index - (firstWeekday - 1) + 1;
                    final date = DateTime(
                      _displayedMonth.year,
                      _displayedMonth.month,
                      day,
                    );
                    final isSelected = DateUtils.isSameDay(date, _selectedDate);
                    final isToday = DateUtils.isSameDay(date, DateTime.now());
                    final today = DateUtils.dateOnly(DateTime.now());
                    final isPast = date.isBefore(today);
                    final isHoliday = _holidayFor(date) != null;

                    return MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          setState(() {
                            _focus = null;
                            _selectedDate = date;
                          });
                          _switchToAppropriateTab(date);
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? colorScheme.primary
                                : isToday
                                ? colorScheme.tertiary.withValues(alpha: 0.1)
                                : isHoliday
                                ? kHolidayColor.withValues(alpha: 0.1)
                                : colorScheme.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isSelected
                                  ? colorScheme.primary
                                  : isToday
                                  ? colorScheme.tertiary
                                  : isHoliday
                                  ? kHolidayColor
                                  : colorScheme.outline.withValues(alpha: 0.4),
                              width: isSelected || isToday || isHoliday
                                  ? 1.5
                                  : 1,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '$day',
                                style: textTheme.titleLarge?.copyWith(
                                  fontWeight: isSelected || isToday
                                      ? FontWeight.bold
                                      : FontWeight.w500,
                                  color: isSelected
                                      ? colorScheme.onPrimary
                                      : isToday
                                      ? colorScheme.tertiary
                                      : isHoliday
                                      ? kHolidayColor
                                      : isPast
                                      ? colorScheme.onSurface.withValues(
                                          alpha: 0.5,
                                        )
                                      : colorScheme.onSurface,
                                ),
                              ),
                              if (isHoliday ||
                                  _canViewHearings &&
                                      _getHearingsCountForDate(date) > 0 ||
                                  _canViewAppointments &&
                                      _getAppointmentsCountForDate(date) > 0)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    spacing: 6,
                                    children: [
                                      if (isHoliday)
                                        Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            color: isSelected
                                                ? const Color(0xFFC4B5FD)
                                                : kHolidayColor,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      if (_canViewHearings &&
                                          _getHearingsCountForDate(date) > 0)
                                        Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            color: Colors.red,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      if (_canViewAppointments &&
                                          _getAppointmentsCountForDate(date) >
                                              0)
                                        Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            color: Colors.green,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          if (_holidayFor(_selectedDate) case final holidayName?) ...[
            const SizedBox(height: 16),
            HolidayDetailsStrip(date: _selectedDate, name: holidayName),
          ],
        ],
      ),
    );
  }

  Widget _buildCasesTabContent(BuildContext context) {
    final hearingsForDate = _getHearingsForDate(_selectedDate);

    if (hearingsForDate.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.event_busy_rounded,
              size: 64,
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 16),
            Text(
              'No hearings scheduled',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Select a date with hearings or add a new hearing date',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: 0.4),
              ),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(20),
      children: hearingsForDate.map((hearing) {
        final caseItem = _cases
            .where((c) => c.id == hearing.caseId)
            .firstOrNull;
        if (caseItem == null) return const SizedBox.shrink();

        final names = _getCaseNames(caseItem);
        final assignedAdvocateName = _getAssignedAdvocateName(
          hearing.assignedTo,
        );

        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: HearingDateCard(
            hearingDateId: hearing.id,
            caseNumber: caseItem.caseNumber ?? 'N/A',
            court: caseItem.court,
            highCourt: caseItem.highCourt,
            bench: caseItem.bench,
            tribunal: caseItem.tribunal,
            subBench: caseItem.subBench,
            applicantName: names['applicant'],
            respondentName: names['respondent'],
            courtProceeding: caseItem.courtProceeding,
            caseType: names['caseType'],
            courtComplex: names['courtComplex'],
            courtNumber: caseItem.courtNumber,
            advocateName: names['advocate'],
            assignedAdvocateName: assignedAdvocateName,
            hearingDate: hearing.date!,
            hearingMode: hearing.hearingMode,
            caseId: caseItem.id,
            applicantAdvocateId: caseItem.applicantAdvocateId,
            respondentAdvocateId: caseItem.respondentAdvocateId,
            onDeleted: () {
              // Refresh the calendar view
              setState(() {});
            },
          ),
        );
      }).toList(),
    );
  }

  Widget _buildAppointmentsTabContent(BuildContext context) {
    // Get filtered appointments based on access permissions
    final filteredAppointments = _getFilteredAppointments();

    // Filter appointments for selected date
    final dateOnly = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
    );

    final appointmentsForDate = filteredAppointments.where((appointment) {
      if (appointment.appointmentDate == null) return false;
      final apptDateOnly = DateTime(
        appointment.appointmentDate!.year,
        appointment.appointmentDate!.month,
        appointment.appointmentDate!.day,
      );
      return apptDateOnly.isAtSameMomentAs(dateOnly);
    }).toList();

    if (appointmentsForDate.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.event_busy_rounded,
              size: 64,
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 16),
            Text(
              'No appointments scheduled',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Select a date with appointments or add a new appointment',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(
                  context,
                ).colorScheme.onSurface.withValues(alpha: 0.4),
              ),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(20),
      children: appointmentsForDate.map((appointment) {
        // Find client if clientId exists
        Client? client;
        if (appointment.clientId != null) {
          client = _clients.firstWhere(
            (c) => c.id == appointment.clientId,
            orElse: () => Client(
              id: '',
              createdAt: DateTime.now(),
              org: false,
              rowDeleted: false,
            ),
          );
          // If client not found, set to null
          if (client.id.isEmpty) {
            client = null;
          }
        }

        // Find appointmentFor user if appointmentFor exists
        AppUser? appointmentForUser;
        if (appointment.appointmentFor != null) {
          appointmentForUser = _users.firstWhere(
            (u) => u.id == appointment.appointmentFor,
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
          // If user not found, set to null
          if (appointmentForUser.id.isEmpty) {
            appointmentForUser = null;
          }
        }

        // Find createdBy user if createdBy exists
        AppUser? createdByUser;
        if (appointment.createdBy != null) {
          createdByUser = _users.firstWhere(
            (u) => u.id == appointment.createdBy,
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
          // If user not found, set to null
          if (createdByUser.id.isEmpty) {
            createdByUser = null;
          }
        }

        final currentUserId = Globals.userDetails?.id;

        bool canEdit = false;
        bool canDelete = false;

        if (currentUserId != null) {
          // Admin can edit and delete all appointments
          if (_isAdmin) {
            canEdit = true;
            canDelete = true;
          } else if (appointment.appointmentFor == currentUserId) {
            // User who owns the appointment can edit and delete
            canEdit = true;
            canDelete = true;
          } else {
            // Check if user has been granted access
            try {
              final access = _appointmentAccessList.firstWhere(
                (a) =>
                    a.accessGivenTo == currentUserId &&
                    a.ownerId == appointment.appointmentFor,
              );
              canEdit = access.update == true;
              canDelete = access.delete == true;
            } catch (e) {
              canEdit = false;
              canDelete = false;
            }
          }
        }

        return Padding(
          padding: const EdgeInsets.only(bottom: 0),
          child: AppointmentCard(
            appointment: appointment,
            client: client,
            appointmentForUser: appointmentForUser,
            createdByUser: createdByUser,
            onEdit: canEdit
                ? () {
                    debugPrint('Edit appointment: ${appointment.id}');
                  }
                : null,
            onDelete: canDelete
                ? () {
                    debugPrint('Delete appointment: ${appointment.id}');
                  }
                : null,
          ),
        );
      }).toList(),
    );
  }
}
