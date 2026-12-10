import '../Common/calendar_range_loader.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:drift/drift.dart' hide Column;
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../../../services/supabase_ref_fetch_service.dart';
import '../../../../Global/functions/user_permission.dart';
import '../Common/add_or_edit_hearing_date.dart';
import '../Common/hearing_date_card.dart';
import '../Common/add_or_edit_appointment.dart';
import '../Common/appointment_card.dart';
import '../Common/appointment_access.dart';
import '../Common/calendar_holiday_widgets.dart';
import '../../../../services/holiday_service.dart';

class CalendarPage extends StatefulWidget {
  const CalendarPage({
    super.key,
    this.openAppointmentsTab = false,
    this.openHearingsTab = false,
    this.preselectedDate,
  });

  /// When true, the Appointments tab is selected on open. Used when the
  /// calendar is opened from an appointment notification.
  final bool openAppointmentsTab;

  /// When true, the Hearings tab is selected on open. Used when the calendar
  /// is opened from a proxy-advocate / hearing notification.
  final bool openHearingsTab;

  /// When set, the calendar opens on this date instead of today. Used when a
  /// notification carries the date of the appointment / hearing it refers to.
  final DateTime? preselectedDate;

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage>
    with TickerProviderStateMixin {
  late TabController _tabController;
  late DateTime _selectedDate;
  late DateTime _displayedMonth; // The month shown in the header
  final _rangeLoader = CalendarRangeLoader();
  late List<DateTime> _days;
  final ScrollController _scrollController = ScrollController();

  static const double _itemWidth = 56;
  static const double _separatorWidth = 12;
  static const double _listPadding = 24;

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
  int _currentTabLength = 2;

  @override
  void initState() {
    super.initState();
    final now = DateUtils.dateOnly(DateTime.now());
    _selectedDate = widget.preselectedDate != null
        ? DateUtils.dateOnly(widget.preselectedDate!)
        : now;
    _displayedMonth = DateTime(_selectedDate.year, _selectedDate.month);
    _generateDays();

    _scrollController.addListener(_onScroll);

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
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging && mounted) {
        setState(() {});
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

    // Scroll to current date after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToSelectedDate(animate: false);
      _selectAppointmentsTab();
      _selectHearingsTab();
    });
  }

  @override
  void dispose() {
    SupabaseRefFetchService.caseTypeNameById.removeListener(_onCaseTypeNames);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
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
    super.dispose();
  }

  void _toggleMenu() {
    if (_overlayEntry == null) {
      _showMenu();
    } else {
      _hideMenu();
    }
  }

  void _showMenu() {
    _overlayEntry = OverlayEntry(
      builder: (context) => Stack(
        children: [
          GestureDetector(
            onTap: _hideMenu,
            behavior: HitTestBehavior.opaque,
            child: Container(color: Colors.transparent),
          ),
          Positioned(
            width: 200,
            child: CompositedTransformFollower(
              link: _layerLink,
              showWhenUnlinked: false,
              targetAnchor: Alignment.topRight,
              followerAnchor: Alignment.bottomRight,
              offset: const Offset(0, -8),
              child: Material(
                color: Colors.transparent,
                child: _buildMenuCard(context),
              ),
            ),
          ),
        ],
      ),
    );

    Overlay.of(context).insert(_overlayEntry!);
  }

  void _openHearingDateDrawer(BuildContext context) {
    final GlobalKey<AddOrEditHearingDateState> hearingDateKey = GlobalKey();

    if (!AppBreakpoints.isCompact(context)) {
      showGeneralDialog(
        context: context,
        barrierLabel: 'Add Hearing Date',
        barrierDismissible: false,
        barrierColor: Colors.black.withValues(alpha: 0.5),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (dialogContext, animation, secondaryAnimation) => Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: () async {
                  final canPop = await hearingDateKey.currentState?.canPop();
                  if ((canPop == true || canPop == null) &&
                      dialogContext.mounted) {
                    Navigator.pop(dialogContext);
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
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  if (mounted) setState(() {});
                },
              ),
            ),
          ],
        ),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return AddOrEditHearingDate(
          key: hearingDateKey,
          onCreated: () {
            Navigator.pop(sheetContext);
            setState(() {}); // Refresh the calendar
          },
        );
      },
    );
  }

  void _openAppointmentDrawer(BuildContext context) {
    final GlobalKey<AddOrEditAppointmentState> appointmentKey = GlobalKey();

    if (!AppBreakpoints.isCompact(context)) {
      showGeneralDialog(
        context: context,
        barrierLabel: 'Add Appointment',
        barrierDismissible: false,
        barrierColor: Colors.black.withValues(alpha: 0.5),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (dialogContext, animation, secondaryAnimation) => Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: () async {
                  final canPop = await appointmentKey.currentState?.canPop();
                  if ((canPop == true || canPop == null) &&
                      dialogContext.mounted) {
                    Navigator.pop(dialogContext);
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
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  if (mounted) setState(() {});
                },
              ),
            ),
          ],
        ),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return AddOrEditAppointment(
          key: appointmentKey,
          onCreated: () {
            Navigator.pop(sheetContext);
            setState(() {}); // Refresh the calendar
          },
        );
      },
    );
  }

  void _openAppointmentAccessDrawer(BuildContext context) {
    final GlobalKey<AppointmentAccessState> accessKey = GlobalKey();

    if (!AppBreakpoints.isCompact(context)) {
      showGeneralDialog(
        context: context,
        barrierLabel: 'Appointment Access',
        barrierDismissible: false,
        barrierColor: Colors.black.withValues(alpha: 0.5),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (dialogContext, animation, secondaryAnimation) => Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: () async {
                  final canPop = await accessKey.currentState?.canPop();
                  if ((canPop == true || canPop == null) &&
                      dialogContext.mounted) {
                    Navigator.pop(dialogContext);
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
              child: AppointmentAccess(
                key: accessKey,
                appointmentId: '',
                onSave: () {
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  if (mounted) setState(() {});
                },
              ),
            ),
          ],
        ),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return AppointmentAccess(
          key: accessKey,
          appointmentId: '',
          onSave: () {
            Navigator.pop(sheetContext);
            setState(() {}); // Refresh the calendar
          },
        );
      },
    );
  }

  void _hideMenu() {
    _overlayEntry?.remove();
    _overlayEntry = null;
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
            color: colorScheme.shadow.withValues(alpha: 0.1),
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
              color: colorScheme.outline.withValues(alpha: 0.2),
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
      hoverColor: colorScheme.primary.withValues(alpha: 0.08),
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

  void _generateDays() {
    // Generate a continuous range: 6 months back to 6 months forward
    final now = DateTime.now();
    final start = DateTime(now.year, now.month - 6, 1);
    final end = DateTime(now.year, now.month + 7, 0); // Last day of month+6
    _days = [];
    for (var d = start; !d.isAfter(end); d = d.add(const Duration(days: 1))) {
      _days.add(d);
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    // Determine which date is at the center of the visible area
    final screenWidth = MediaQuery.of(context).size.width;
    final centerOffset =
        _scrollController.offset + (screenWidth / 2) - _listPadding;
    final centerIndex = (centerOffset / (_itemWidth + _separatorWidth))
        .floor()
        .clamp(0, _days.length - 1);
    final centerDate = _days[centerIndex];

    if (centerDate.month != _displayedMonth.month ||
        centerDate.year != _displayedMonth.year) {
      setState(() {
        _displayedMonth = DateTime(centerDate.year, centerDate.month);
      });
    }
  }

  void _scrollToSelectedDate({bool animate = true}) {
    final index = _days.indexWhere(
      (day) => DateUtils.isSameDay(day, _selectedDate),
    );
    if (index != -1) {
      final offset = (index * (_itemWidth + _separatorWidth)).toDouble();
      final screenWidth = MediaQuery.of(context).size.width;
      final targetOffset =
          offset - (screenWidth / 2) + (_itemWidth / 2) + _listPadding;

      if (_scrollController.hasClients) {
        final maxScroll = _scrollController.position.maxScrollExtent;
        final clamped = targetOffset.clamp(0.0, maxScroll);

        if (animate) {
          _scrollController.animateTo(
            clamped,
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeInOut,
          );
        } else {
          _scrollController.jumpTo(clamped);
        }
      }
    }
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

  String _getWeekday(int weekday) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[weekday - 1];
  }

  int _getHearingsCount(DateTime date) {
    return _getHearingsCountForDate(date);
  }

  int _getDeadlinesCount(DateTime date) {
    return _getAppointmentsCountForDate(date);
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
        if (!_tabController.indexIsChanging && mounted) {
          setState(() {});
        }
      });
      _currentTabLength = newLength;
      if (widget.openAppointmentsTab) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _selectAppointmentsTab();
        });
      }
      if (widget.openHearingsTab) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _selectHearingsTab();
        });
      }
    }
  }

  /// Selects the Appointments tab when the calendar is opened from an
  /// appointment notification. The appointments tab is at index 1 when the
  /// Hearings tab is also visible, otherwise at index 0.
  void _selectAppointmentsTab() {
    if (!widget.openAppointmentsTab || !_canViewAppointments) return;
    final index = _canViewHearings ? 1 : 0;
    if (index < _tabController.length && _tabController.index != index) {
      _tabController.animateTo(index);
    }
  }

  /// Selects the Hearings tab when the calendar is opened from a hearing
  /// notification. The hearings tab is at index 0 whenever it is visible.
  void _selectHearingsTab() {
    if (!widget.openHearingsTab || !_canViewHearings) return;
    if (_tabController.length > 0 && _tabController.index != 0) {
      _tabController.animateTo(0);
    }
  }

  void _switchToAppropriateTab(DateTime date) {
    if (!_canViewHearings && !_canViewAppointments) return;
    // When opened from an appointment notification, stay on the Appointments
    // tab instead of auto-switching based on which events the date has.
    if (widget.openAppointmentsTab && _canViewAppointments) return;
    // When opened from a hearing notification, stay on the Hearings tab.
    if (widget.openHearingsTab && _canViewHearings) return;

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
      if (mounted) {
        setState(() {
          _appointments = appointments;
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

  void _setupAppointmentAccessStream() {
    _appointmentAccessSub?.cancel();
    final db = AppDatabase.instance;

    final query = db.select(db.appointmentAccess)
      ..where((t) => t.rowDeleted.equals(false));

    _appointmentAccessSub = query.watch().listen((accessList) {
      if (mounted) {
        setState(() {
          _appointmentAccessList = accessList;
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
    final filteredAppointments = _getFilteredAppointments();
    final dateOnly = DateTime(date.year, date.month, date.day);
    return filteredAppointments.where((appt) {
      if (appt.appointmentDate == null) return false;
      final apptDateOnly = DateTime(
        appt.appointmentDate!.year,
        appt.appointmentDate!.month,
        appt.appointmentDate!.day,
      );
      return apptDateOnly.isAtSameMomentAs(dateOnly);
    }).length;
  }

  /// Filter appointments based on user permissions and access grants
  List<Appointment> _getFilteredAppointments() {
    final currentUserId = Globals.userDetails?.id;
    if (currentUserId == null) return [];

    // Admin can view all appointments
    if (_isAdmin) {
      return _appointments;
    }

    // Filter appointments based on:
    // 1. User's own appointments (appointmentFor == currentUserId)
    // 2. Appointments where user has been granted access (access_given_to == currentUserId)
    return _appointments.where((appointment) {
      // Check if appointment is assigned to this user
      if (appointment.appointmentFor == currentUserId) {
        return true;
      }

      // Check if user has been granted access
      final hasAccess = _appointmentAccessList.any((access) {
        return access.ownerId == appointment.appointmentFor &&
            access.accessGivenTo == currentUserId;
      });

      return hasAccess;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    _rangeLoader.ensureMonthOf(_displayedMonth);
    _rangeLoader.ensureMonthOf(_selectedDate);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                // Header (Calendar, Search)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          Text(
                            'Calendar',
                            style: textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onSurface,
                            ),
                          ),
                          Text(
                            '${_getMonth(_displayedMonth.month)} ${_displayedMonth.year}',
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          IconButton(
                            onPressed: () {
                              setState(() {
                                final now = DateUtils.dateOnly(DateTime.now());
                                _selectedDate = now;
                                _displayedMonth = now;
                              });
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                _scrollToSelectedDate();
                              });
                            },
                            icon: Icon(
                              Icons.today_rounded,
                              color: colorScheme.primary,
                            ),
                            tooltip: 'Go to Today',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                          // Legend Card
                          Wrap(
                            alignment: WrapAlignment.end,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              if (_canViewHearings)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: const BoxDecoration(
                                        color: Colors.red,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'Hearing',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colorScheme.onSurface
                                            .withValues(alpha: 0.7),
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              if (_canViewAppointments)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: const BoxDecoration(
                                        color: Colors.green,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'Appointment',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colorScheme.onSurface
                                            .withValues(alpha: 0.7),
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              const HolidayLegendItem(dotSize: 6),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                // Days List
                SizedBox(
                  height: 80,
                  child: ListView.separated(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    scrollDirection: Axis.horizontal,
                    itemCount: _days.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(width: 12),
                    itemBuilder: (context, index) {
                      final day = _days[index];
                      final isSelected = DateUtils.isSameDay(
                        day,
                        _selectedDate,
                      );
                      final isToday = DateUtils.isSameDay(day, DateTime.now());
                      final today = DateUtils.dateOnly(DateTime.now());
                      final isPast = day.isBefore(today);
                      final isHoliday = _holidayFor(day) != null;

                      return MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: () {
                            setState(() {
                              _selectedDate = day;
                            });
                            _scrollToSelectedDate();
                            _switchToAppropriateTab(day);
                          },
                          child: Container(
                            width: 56,
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? colorScheme.primary
                                  : isToday
                                  ? colorScheme.tertiary.withValues(alpha: 0.1)
                                  : isHoliday
                                  ? kHolidayColor.withValues(alpha: 0.1)
                                  : colorScheme.outline.withValues(alpha: 0.3),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSelected
                                    ? colorScheme.primary
                                    : isToday
                                    ? colorScheme.tertiary
                                    : isHoliday
                                    ? kHolidayColor
                                    : colorScheme.outline.withValues(alpha: 1),
                                width: isHoliday ? 1.5 : 1,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  _getWeekday(day.weekday),
                                  style: textTheme.labelSmall?.copyWith(
                                    color: isSelected
                                        ? colorScheme.onPrimary
                                        : isToday
                                        ? colorScheme.tertiary
                                        : isPast
                                        ? colorScheme.onSurface.withValues(
                                            alpha: 0.5,
                                          )
                                        : colorScheme.onSurface.withValues(
                                            alpha: 0.6,
                                          ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${day.day}',
                                  style: textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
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
                                // Event indicators (dots)
                                if (isHoliday ||
                                    _canViewHearings &&
                                        _getHearingsCountForDate(day) > 0 ||
                                    _canViewAppointments &&
                                        _getAppointmentsCountForDate(day) > 0)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      spacing: 3,
                                      children: [
                                        if (isHoliday)
                                          Container(
                                            width: 4,
                                            height: 4,
                                            decoration: BoxDecoration(
                                              color: isSelected
                                                  ? const Color(0xFFC4B5FD)
                                                  : kHolidayColor,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                        if (_canViewHearings &&
                                            _getHearingsCountForDate(day) > 0)
                                          Container(
                                            width: 4,
                                            height: 4,
                                            decoration: const BoxDecoration(
                                              color: Colors.red,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                        if (_canViewAppointments &&
                                            _getAppointmentsCountForDate(day) >
                                                0)
                                          Container(
                                            width: 4,
                                            height: 4,
                                            decoration: const BoxDecoration(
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
                  ),
                ),
                if (_holidayFor(_selectedDate) case final holidayName?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: HolidayDetailsStrip(
                      date: _selectedDate,
                      name: holidayName,
                    ),
                  ),
                const SizedBox(height: 8),

                // Main Content Body (Tabs + List)
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                    ).copyWith(top: 0),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest.withValues(
                        alpha: 0.1,
                      ),
                    ),
                    child: Column(
                      children: [
                        // Native Tab Bar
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
                                      horizontal: 6,
                                    ),
                                    tabs: [
                                      if (_canViewHearings)
                                        Tab(
                                          text:
                                              'Hearings (${_getHearingsCount(_selectedDate)})',
                                        ),
                                      if (_canViewAppointments)
                                        Tab(
                                          text:
                                              'Appointments (${_getDeadlinesCount(_selectedDate)})',
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              if (_canViewAppointments &&
                                  _tabController.index ==
                                      (_canViewHearings ? 1 : 0))
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: colorScheme.primary,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: IconButton(
                                    onPressed: () {
                                      _openAppointmentAccessDrawer(context);
                                    },
                                    icon: const Icon(
                                      Icons.security_rounded,
                                      size: 18,
                                    ),
                                    color: colorScheme.onPrimary,
                                    tooltip: 'Appointment Access',
                                    padding: const EdgeInsets.all(4),
                                  ),
                                ),
                            ],
                          ),
                        const SizedBox(height: 12),

                        // Tab View Content
                        if (_canViewHearings || _canViewAppointments)
                          Expanded(
                            child: TabBarView(
                              controller: _tabController,
                              children: [
                                if (_canViewHearings)
                                  _buildTabBody(
                                    isEmpty:
                                        _getHearingsCountForDate(
                                          _selectedDate,
                                        ) ==
                                        0,
                                    child: _buildCasesTabContent(context),
                                  ),
                                if (_canViewAppointments)
                                  _buildTabBody(
                                    isEmpty:
                                        _getAppointmentsCountForDate(
                                          _selectedDate,
                                        ) ==
                                        0,
                                    child: _buildAppointmentsTabContent(
                                      context,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      floatingActionButton: (_canCreateHearings || _canCreateAppointments)
          ? CompositedTransformTarget(
              link: _layerLink,
              child: FloatingActionButton.extended(
                onPressed: _toggleMenu,
                backgroundColor: colorScheme.primary,
                foregroundColor: colorScheme.onPrimary,
                icon: const Icon(Icons.add),
                label: const Text('New'),
              ),
            )
          : null,
    );
  }

  /// Wraps a tab's content. When the tab has no items, the empty-state card is
  /// stretched to the full height of the tab viewport so it lands in the
  /// vertical middle of the tab area instead of hugging the top.
  Widget _buildTabBody({required bool isEmpty, required Widget child}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: 6,
          ).copyWith(bottom: isEmpty ? 0 : 100),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: isEmpty ? constraints.maxHeight : 0,
            ),
            child: child,
          ),
        );
      },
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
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
          padding: const EdgeInsets.only(bottom: 16),
          child: AppointmentCard(
            appointment: appointment,
            client: client,
            appointmentForUser: appointmentForUser,
            createdByUser: createdByUser,
            onEdit: canEdit
                ? () {
                    // Edit appointment logic
                  }
                : null,
            onDelete: canDelete
                ? () {
                    // Delete appointment logic
                  }
                : null,
          ),
        );
      }).toList(),
    );
  }
}
