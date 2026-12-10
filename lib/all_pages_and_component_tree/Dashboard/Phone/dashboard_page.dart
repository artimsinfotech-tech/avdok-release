import 'package:avdok/Global/widgets/phone_scaffold.dart';
import '../../Cases/Common/Functions/cases_list_sync.dart';
import 'dart:async';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:rxdart/rxdart.dart';
import 'package:intl/intl.dart';

import '../../../../database/database.dart';
import '../../../../services/auth_services.dart';
import '../../../../services/globals.dart';
import '../../../../services/notification_service.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/navigation/slide_page_route.dart';
import '../../../../Global/Components/adaptive_profile_avatar.dart';


import 'package:avdok/all_pages_and_component_tree/Onboarding/Common/onboarding_page.dart';

import 'package:avdok/all_pages_and_component_tree/Notifications/Phone/notifications_phone.dart';

import '../Common/activity_chart.dart';
import '../Common/metric_card.dart';
import '../Common/missing_hearing_date_card.dart';
import '../../Cases/Common/Functions/case_next_date.dart';
import '../../../Global/functions/home_tab_request.dart';
import '../../Calendar/Common/hearing_date_card.dart';
import '../../Calendar/Common/appointment_card.dart';
import '../../Tasks/Common/assigned_employee_card.dart';
import '../../Tasks/Common/task_card.dart';
import 'package:avdok/services/hierarchy.dart';

class DashboardPage extends StatefulWidget {
  final VoidCallback? onNavigateToCalendar;
  final VoidCallback? onNavigateToTasks;
  final VoidCallback? onNavigateToCases;

  const DashboardPage({
    super.key,
    this.onNavigateToCalendar,
    this.onNavigateToTasks,
    this.onNavigateToCases,
  });

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  int _unreadCount = 0;
  StreamSubscription? _notificationSub;

  StreamSubscription? _dashboardSub;
  StreamSubscription<List<Appointment>>? _appointmentsSub;
  StreamSubscription<List<AppointmentAccessData>>? _appointmentAccessSub;
  StreamSubscription<List<Client>>? _clientsSub;

  // Data holders
  int _ongoingCasesCount = 0;
  int _closedCasesCount = 0;
  int _totalCasesCount = 0;
  int _todayAppointmentsCount = 0;

  List<HearingDate> _nextCourtDates = [];
  List<Appointment> _appointments = [];
  List<AppointmentAccessData> _appointmentAccessList = [];
  List<AppTask> _tasks = [];
  List<AssignedTask> _assignedTasks = [];
  List<AppUser> _users = [];
  List<Case> _cases = [];
  List<Client> _clients = [];



  Permission? _taskPermission;
  bool _canViewTasks = false;
  bool _canViewHearing = false;
  bool _canViewCalendar = false;
  bool _canViewCasesTab = false;
  int _missingNextDateCount = 0;

  // Partial sync: a large firm has only part of its cases on the device, so
  // the case totals come from the server.
  final _caseStats = CasesListSync(completeIfSmall: false);
  List<Case>? _lastCases;
  int _selectedTaskTabIndex = 0;
  bool _isAdmin = false;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _notificationSub = NotificationService.unreadCountStream.listen((count) {
      if (mounted) setState(() => _unreadCount = count);
    });

    _ongoingCasesCount      = DashboardCache.ongoingCases;
    _closedCasesCount       = DashboardCache.closedCases;
    _totalCasesCount        = DashboardCache.totalCases;
    _todayAppointmentsCount = DashboardCache.todayAppointments;
    _nextCourtDates         = DashboardCache.nextCourtDates;
    _tasks                  = DashboardCache.tasks;
    _assignedTasks          = DashboardCache.assignedTasks;
    _users                  = DashboardCache.users;
    _cases                  = DashboardCache.cases;
    _clients                = DashboardCache.clients;
    _appointments           = DashboardCache.appointments;
    _appointmentAccessList  = DashboardCache.appointmentAccessList;
    _taskPermission         = DashboardCache.taskPermission;
    _isAdmin                = DashboardCache.isAdmin;
    _canViewTasks           = DashboardCache.canViewTasks;
    _canViewHearing         = DashboardCache.canViewHearing;
    _canViewCalendar        = DashboardCache.canViewCalendar;
    
    _caseStats.addListener(_onCaseStats);
    unawaited(_caseStats.start());
    _initDashboardStream();
    _setupAppointmentStreams();
  }

  void _goToCalendar() {
    widget.onNavigateToCalendar?.call();
  }

  void _goToTasks() {
    widget.onNavigateToTasks?.call();
  }

  @override
  void dispose() {
    _notificationSub?.cancel();
    _dashboardSub?.cancel();
    _caseStats.removeListener(_onCaseStats);
    _caseStats.dispose();
    _appointmentsSub?.cancel();
    _appointmentAccessSub?.cancel();
    _clientsSub?.cancel();
    super.dispose();
  }

  void _setupAppointmentStreams() {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;

    // Appointments Stream
    final appointmentsQuery = db.select(db.appointments)
      ..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) {
      appointmentsQuery.where((t) => t.firmId.equals(firmId));
    }
    _appointmentsSub = appointmentsQuery.watch().listen((appointments) {
      if (mounted) {
        setState(() {
          _appointments = appointments;
          DashboardCache.appointments = appointments;
        });
      }
    });

    // Appointment Access Stream
    final accessQuery = db.select(db.appointmentAccess)
      ..where((t) => t.rowDeleted.equals(false));
    _appointmentAccessSub = accessQuery.watch().listen((accessList) {
      if (mounted) {
        setState(() {
          _appointmentAccessList = accessList;
          DashboardCache.appointmentAccessList = accessList;
        });
      }
    });

    // Clients Stream
    final clientsQuery = db.select(db.clients)
      ..where((c) => c.rowDeleted.equals(false));
    if (firmId != null) {
      clientsQuery.where((c) => c.firmId.equals(firmId));
    }
    _clientsSub = clientsQuery.watch().listen((clients) {
      if (mounted) {
        setState(() {
          _clients = clients;
          DashboardCache.clients = clients;
        });
      }
    });

    // Court reference data (court complexes / case types) is fetched from
    // Supabase in initState instead of streaming from the removed Drift tables.
  }

  List<Appointment> _getFilteredAppointments() {
    final currentUserId = Globals.userDetails?.id;
    final isAdmin = Globals.userDetails?.admin == true || Globals.userDetails?.adminAdvocate == true;
    if (currentUserId == null) return [];

    if (isAdmin) {
      return _appointments;
    }

    return _appointments.where((appointment) {
      if (appointment.appointmentFor == currentUserId) {
        return true;
      }
      final hasAccess = _appointmentAccessList.any((access) {
        return access.ownerId == appointment.appointmentFor &&
            access.accessGivenTo == currentUserId;
      });
      return hasAccess;
    }).toList();
  }

  void _onCaseStats() {
    final counts = _caseStats.serverCounts;
    if (!mounted || counts == null) return;
    setState(() {
      _totalCasesCount = counts.total;
      _ongoingCasesCount = counts.ongoing;
      _closedCasesCount = counts.closed;
      DashboardCache.totalCases = counts.total;
      DashboardCache.ongoingCases = counts.ongoing;
      DashboardCache.closedCases = counts.closed;
    });
  }

  void _initDashboardStream() {
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    final currentUserId = Globals.userDetails?.id;
    final isAdmin = Globals.userDetails?.admin == true || Globals.userDetails?.adminAdvocate == true;

    final casesStream = (db.select(db.cases)..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))).watch();
    final appointmentsStream = (db.select(db.appointments)..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))).watch();
    final assignedTasksStream = (db.select(db.assignedTasks)..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))).watch();
    final tasksStream = (db.select(db.appTasks)..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))).watch();
    final usersStream = (db.select(db.appUsers)..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))).watch();
    final hearingDatesStream = (db.select(db.hearingDates)..where((t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false))).watch();
    final appointmentAccessStream = (db.select(db.appointmentAccess)..where((t) => t.rowDeleted.equals(false))).watch();

    final hearingPermissionStream = watchUserPermission('calender_hearing_date');
    final tasksPermissionStream = watchUserPermission('tasks');
    final appointmentPermissionStream = watchUserPermission('calender_appointments');
    final casesPermissionStream = watchUserPermission('cases');

    _dashboardSub = Rx.combineLatestList([
      casesStream,
      appointmentsStream,
      assignedTasksStream,
      tasksStream,
      usersStream,
      hearingDatesStream,
      appointmentAccessStream,
      hearingPermissionStream,
      tasksPermissionStream,
      appointmentPermissionStream,
      casesPermissionStream,
    ]).map((list) {
      return {
        'cases': list[0],
        'appointments': list[1],
        'assignedTasks': list[2],
        'tasks': list[3],
        'users': list[4],
        'hearingDates': list[5],
        'appointmentAccess': list[6],
        'hearingPerm': list[7],
        'taskPerm': list[8],
        'appointmentPerm': list[9],
        'casesPerm': list[10],
      };
    }).listen((data) {
      if (!mounted) return;

      final cases = data['cases'] as List<Case>;
      final assignedTasks = data['assignedTasks'] as List<AssignedTask>;
      final tasks = data['tasks'] as List<AppTask>;
      final users = data['users'] as List<AppUser>;
      final hearingDates = data['hearingDates'] as List<HearingDate>;
      final hearingPerm = data['hearingPerm'] as Permission;
      final taskPerm = data['taskPerm'] as Permission;
      final appointmentPerm = data['appointmentPerm'] as Permission;
      final casesPerm = data['casesPerm'] as Permission;


      final Set<String> visibleUserIds = {currentUserId ?? ''};
      if (currentUserId != null) {
        visibleUserIds.addAll(_getAllSubordinateIds(currentUserId, users));
      }

      final canViewAllCases = isAdmin || hearingPerm.hasCanViewAll;
      final filteredCases = canViewAllCases
          ? cases
          : cases.where((c) => visibleUserIds.contains(c.applicantAdvocateId) || visibleUserIds.contains(c.respondentAdvocateId)).toList();

      // Open cases with no upcoming hearing date, for the alert card. Uses the
      // Cases tab's own visibility rules, not the hearing permission.
      final seesAllCasesTab = Globals.userDetails?.admin == true ||
          Globals.userDetails?.adminAdvocate == true ||
          Globals.userDetails?.designationId == null;
      final canViewCasesTab = seesAllCasesTab || casesPerm.hasCanView;
      final casesTabCases = (seesAllCasesTab || casesPerm.hasCanViewAll)
          ? cases
          : cases.where((c) => visibleUserIds.contains(c.applicantAdvocateId) || visibleUserIds.contains(c.respondentAdvocateId)).toList();
      final missingDateCount = canViewCasesTab
          ? caseIdsNeedingNextDate(casesTabCases, hearingDates).length
          : 0;

      // Only on a change of the cases themselves (this fires for every table).
      if (!identical(cases, _lastCases)) {
        _lastCases = cases;
        _caseStats.refreshCounts(canViewAllCases ? null : visibleUserIds);
        // The cases needing a next date come onto the device once; the local
        // rule above then counts them right.
        if (canViewCasesTab) {
          unawaited(_caseStats.ensureNextDateCases(
            (seesAllCasesTab || casesPerm.hasCanViewAll) ? null : visibleUserIds,
          ));
        }
      }
      final serverCounts = _caseStats.serverCounts;

      setState(() {
        _totalCasesCount = serverCounts?.total ?? filteredCases.length;
        _ongoingCasesCount = serverCounts?.ongoing ?? filteredCases.where((c) => c.caseStatus != 'Closed').length;
        _closedCasesCount = serverCounts?.closed ?? filteredCases.where((c) => c.caseStatus == 'Closed').length;
        _isAdmin = isAdmin;
        _canViewCasesTab = canViewCasesTab;
        _missingNextDateCount = missingDateCount;

        _canViewTasks = isAdmin || taskPerm.hasCanView || taskPerm.hasManagesApproval;
        _canViewHearing = isAdmin || hearingPerm.hasCanView || hearingPerm.hasManagesApproval;
        _canViewCalendar = isAdmin || appointmentPerm.hasCanView || appointmentPerm.hasManagesApproval;

        _tasks = tasks;
        _assignedTasks = assignedTasks;
        _users = users;
        _cases = cases;
        _taskPermission = taskPerm;

        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        
        _nextCourtDates = hearingDates
            .where((h) {
              if (h.date == null) return false;
              final date = DateTime(h.date!.year, h.date!.month, h.date!.day);
              return !date.isBefore(today);
            })
            .take(4)
            .toList();

        final allAppointments = data['appointments'] as List<Appointment>;
        final accessList = data['appointmentAccess'] as List<AppointmentAccessData>;

        List<Appointment> visibleAppointments;
        if (currentUserId == null) {
          visibleAppointments = [];
        } else if (isAdmin) {
          visibleAppointments = allAppointments;
        } else {
          visibleAppointments = allAppointments.where((appointment) {
            if (appointment.appointmentFor == currentUserId) return true;
            final hasAccess = accessList.any((access) {
              return access.ownerId == appointment.appointmentFor &&
                  access.accessGivenTo == currentUserId;
            });
            return hasAccess;
          }).toList();
        }

        _todayAppointmentsCount = visibleAppointments.where((a) {
          if (a.appointmentDate == null) return false;
          final date = DateTime(a.appointmentDate!.year, a.appointmentDate!.month, a.appointmentDate!.day);
          return date.isAtSameMomentAs(today);
        }).length;

        _isLoading = false;

        DashboardCache.ongoingCases       = _ongoingCasesCount;
        DashboardCache.closedCases        = _closedCasesCount;
        DashboardCache.totalCases         = _totalCasesCount;
        DashboardCache.todayAppointments  = _todayAppointmentsCount;
        DashboardCache.nextCourtDates     = _nextCourtDates;
        DashboardCache.tasks              = _tasks;
        DashboardCache.assignedTasks      = _assignedTasks;
        DashboardCache.users              = _users;
        DashboardCache.cases              = _cases;
        DashboardCache.clients            = _clients;
        DashboardCache.taskPermission     = _taskPermission;
        DashboardCache.isAdmin            = _isAdmin;
        DashboardCache.canViewTasks       = _canViewTasks;
        DashboardCache.canViewHearing     = _canViewHearing;
        DashboardCache.canViewCalendar    = _canViewCalendar;
      });
    });
  }

  Set<String> _getAllSubordinateIds(String userId, List<AppUser> allUsers) {
    final Set<String> subordinateIds = {};
    final List<String> queue = [userId];

    while (queue.isNotEmpty) {
      final currentId = queue.removeLast();
      final directSubordinates = allUsers.where((u) => !u.rowDeleted && u.managerIdList.contains(currentId));

      for (final subordinate in directSubordinates) {
        if (!subordinateIds.contains(subordinate.id)) {
          subordinateIds.add(subordinate.id);
          queue.add(subordinate.id);
        }
      }
    }
    return subordinateIds;
  }

  String get _currentUserId => Globals.userDetails?.id ?? '';

  List<String> get _tabs {
    if (_isAdmin) return const ['Created Tasks'];
    final canCreate = _taskPermission?.hasCanCreate ?? false;
    if (canCreate) return const ['Received Tasks', 'Created Tasks'];
    return const ['Received Tasks'];
  }

  List<AppTask> _buildFilteredTasks() {
    final isReceivedTab = !_isAdmin && _selectedTaskTabIndex == 0;
    final base = _tasks.where((task) {
      final assignees = _assignedTasks.where((a) => a.taskId == task.id).toList();
      if (isReceivedTab) return assignees.any((a) => a.assignedTo == _currentUserId);
      if (_isAdmin) return true;
      return task.taskCreatedBy == _currentUserId;
    }).toList();

    return base.where((task) {
      if (isReceivedTab) {
        final assignment = _assignedTasks.firstWhere(
          (a) => a.taskId == task.id && a.assignedTo == _currentUserId,
          orElse: () => _assignedTasks.first, 
        );
        return !assignment.submitted;
      }
      final status = _taskStatus(task.id);
      return status != 'Completed';
    }).toList();
  }

  String _getUserName(String? userId) {
    if (userId == null) return 'N/A';
    try {
      return _users.firstWhere((u) => u.id == userId).name ?? 'Unknown';
    } catch (_) {
      return 'Unknown';
    }
  }

  String _taskTypeName(String? taskType) {
    return (taskType == null || taskType.isEmpty) ? 'Unknown' : taskType;
  }

  Case? _caseForTask(String? caseId) {
    if (caseId == null) return null;
    return _cases.where((c) => c.id == caseId).firstOrNull;
  }

  Map<String, String?> _getCaseNames(Case caseItem) {
    final courtProceeding = caseItem.courtProceeding;
    String? applicantName;
    String? respondentName;

    if (courtProceeding == 'Applicant') {
      if (caseItem.applicantClientId != null) {
        final client = _clients.where((c) => c.id == caseItem.applicantClientId).firstOrNull;
        applicantName = client?.name;
      }
      respondentName = caseItem.respondentName;
    } else if (courtProceeding == 'Respondent') {
      applicantName = caseItem.applicantName;
      if (caseItem.respondentClientId != null) {
        final client = _clients.where((c) => c.id == caseItem.respondentClientId).firstOrNull;
        respondentName = client?.name;
      }
    } else {
      applicantName = caseItem.applicantName;
      respondentName = caseItem.respondentName;
    }

    final courtComplexName = caseItem.courtComplex;
    final caseTypeName = caseItem.caseType;

    String? advocateName;
    if (caseItem.applicantAdvocateId != null) {
      final advocate = _users.where((u) => u.id == caseItem.applicantAdvocateId).firstOrNull;
      advocateName = advocate?.name;
    } else if (caseItem.respondentAdvocateId != null) {
      final advocate = _users.where((u) => u.id == caseItem.respondentAdvocateId).firstOrNull;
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

  List<AssignedTask> _assignedRowsForTask(String taskId) {
    return _assignedTasks.where((a) => a.taskId == taskId).toList();
  }

  String _taskStatus(String taskId) {
    final rows = _assignedRowsForTask(taskId);
    if (rows.isEmpty) return 'Pending';
    final allSubmitted = rows.every((r) => r.submitted);
    if (allSubmitted) return 'Completed';
    final anySubmitted = rows.any((r) => r.submitted);
    return anySubmitted ? 'In Progress' : 'Pending';
  }

  DateTime? _expectedDate(String taskId) {
    final rows = _assignedRowsForTask(taskId).where((r) => r.expectedSubmissionDate != null).toList();
    if (rows.isEmpty) return null;
    rows.sort((a, b) => a.expectedSubmissionDate!.compareTo(b.expectedSubmissionDate!));
    return rows.first.expectedSubmissionDate;
  }

  List<AssignedEmployeeEntry> _getEmployeeEntries(String taskId) {
    final assignments = _assignedRowsForTask(taskId);
    return assignments.map((a) {
      final user = _users.where((u) => u.id == a.assignedTo).firstOrNull;
      return AssignedEmployeeEntry(
        id: a.id,
        employeeId: user?.id ?? '',
        userId: user?.userId ?? '',
        name: user?.name ?? 'Unknown',
        imageUrl: user?.userImage,
        expectedSubmissionDate: a.expectedSubmissionDate != null
            ? DateFormat('dd MMM yyyy, hh:mm a').format(a.expectedSubmissionDate!.toLocal())
            : null,
        submissionDate: a.actualSubmittedDate != null
            ? DateFormat('dd MMM yyyy, hh:mm a').format(a.actualSubmittedDate!.toLocal())
            : null,
        submissionMessage: a.submissionMessage,
        logs: a.logs,
        status: a.redo
            ? AssignedTaskStatus.redo
            : a.submitted
                ? AssignedTaskStatus.submitted
                : a.pending
                    ? AssignedTaskStatus.pending
                    : AssignedTaskStatus.inProgress,
        redo: a.redo,
        redoReason: a.redoReason,
        pending: a.pending,
      );
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final userName = Globals.userDetails?.name ?? 'Advocate';

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Custom App Bar Area
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: () async {
                            final navigator = Navigator.of(context);
                            await AuthService.signOut();
                            Globals.userDetails = null;
                            Globals.firmDetails = null;
                            if (mounted) {
                              navigator.pushAndRemoveUntil(
                                MaterialPageRoute(
                                  builder: (_) => const OnboardingPage(),
                                ),
                                (route) => false,
                              );
                            }
                          },
                          child: Text(
                            'Welcome back,',
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.6,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        userName,
                        style: textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          IconButton(
                            icon: Icon(
                              Icons.notifications_none_rounded,
                              color: colorScheme.onSurface,
                            ),
                            onPressed: () async {
                              await Navigator.push(
                                context,
                                SlidePageRoute(
                                  builder: (context) =>
                                      const NotificationsPhone(),
                                ),
                              );
                            },
                          ),
                          if (_unreadCount > 0)
                            Positioned(
                              right: 6,
                              top: 6,
                              child: Container(
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  color: colorScheme.error,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colorScheme.surface,
                                    width: 2,
                                  ),
                                ),
                                constraints: const BoxConstraints(
                                  minWidth: 16,
                                  minHeight: 16,
                                ),
                                child: Text(
                                  _unreadCount > 99 ? '99+' : '$_unreadCount',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 8),
                      // Listens so a photo changed elsewhere (picked up by
                      // the launch sync or realtime) replaces the old one
                      // without waiting for another rebuild of this page.
                      ValueListenableBuilder(
                        valueListenable: Globals.userDetailsListenable,
                        builder: (context, user, _) => AdaptiveProfileAvatar(
                          imageUrl: user?.userImage,
                          name: user?.name ?? 'User',
                          radius: 25,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 32),

              // Metrics Row
              Row(
                children: [
                  Expanded(
                    child: MetricCard(
                      icon: CupertinoIcons.briefcase_fill,
                      iconColor: Colors.orange,
                      value: '$_ongoingCasesCount',
                      label: 'Ongoing Cases',
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: MetricCard(
                      icon: CupertinoIcons.calendar_badge_plus,
                      iconColor: colorScheme.tertiary,
                      value: '$_todayAppointmentsCount',
                      label: "Today's Appointments",
                    ),
                  ),
                ],
              ),
              // Hidden while a full sync is running (or failed): cases and
              // hearing dates arrive separately, so the count would be wrong.
              ListenableBuilder(
                listenable: Listenable.merge([fullSyncInProgress, syncDownloadError]),
                builder: (context, _) {
                  if (fullSyncInProgress.value ||
                      syncDownloadError.value != null ||
                      !_canViewCasesTab ||
                      _missingNextDateCount <= 0) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: MissingHearingDateCard(
                      count: _missingNextDateCount,
                      showButton: false,
                      onView: () {
                        CasesFilterRequest.request(kNoNextDateFilter);
                        widget.onNavigateToCases?.call();
                      },
                    ),
                  );
                },
              ),
              const SizedBox(height: 32),

              // Activity Chart
              const ActivityChart(),
              const SizedBox(height: 32),

              // Court Dates Section
              if (_canViewHearing) Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Next Hearing Dates',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  TextButton(
                    onPressed: _goToCalendar,
                    child: Text(
                      'View All',
                      style: textTheme.labelLarge?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              if (_canViewHearing) const SizedBox(height: 16),
              if (_canViewHearing) _nextCourtDates.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.gavel_rounded,
                              size: 48,
                              color: colorScheme.onSurface.withValues(alpha: 0.18),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No upcoming hearing dates',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurface.withValues(alpha: 0.45),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Your next court dates will appear here',
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurface.withValues(alpha: 0.3),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.zero,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _nextCourtDates.length,
                      separatorBuilder: (_, index) => const SizedBox(height: 16),
                      itemBuilder: (context, index) {
                        final hearing = _nextCourtDates[index];
                        final caseItem = _caseForTask(hearing.caseId);
                        
                        if (caseItem == null) return const SizedBox();

                        final names = _getCaseNames(caseItem);
                        final assignedAdvocateName = _getUserName(hearing.assignedTo);

                        return HearingDateCard(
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
                          showActions: false,
                          showDate: true,
                          onDeleted: () {},
                        );
                      },
                    ),
              if (_canViewHearing) const SizedBox(height: 32),

              // Appointments Section
              if (_canViewCalendar) Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Today\'s Appointments',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  TextButton(
                    onPressed: _goToCalendar,
                    child: Text(
                      'View All',
                      style: textTheme.labelLarge?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              if (_canViewCalendar) const SizedBox(height: 16),
              if (_canViewCalendar) Builder(builder: (context) {
                final now = DateTime.now();
                final today = DateTime(now.year, now.month, now.day);
                final filtered = _getFilteredAppointments().where((a) {
                  if (a.appointmentDate == null) return false;
                  final d = DateTime(
                    a.appointmentDate!.year,
                    a.appointmentDate!.month,
                    a.appointmentDate!.day,
                  );
                  return d.isAtSameMomentAs(today);
                }).toList();

                if (filtered.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.event_busy_rounded,
                            size: 48,
                            color: colorScheme.onSurface.withValues(alpha: 0.18),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No appointments today',
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurface.withValues(alpha: 0.45),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Today\'s scheduled appointments will appear here',
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(alpha: 0.3),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return Column(
                  children: filtered.map((appointment) {
                    Client? client;
                    if (appointment.clientId != null) {
                      try {
                        final c = _clients.firstWhere(
                          (c) => c.id == appointment.clientId,
                        );
                        if (c.id.isNotEmpty) client = c;
                      } catch (_) {}
                    }

                    AppUser? appointmentForUser;
                    if (appointment.appointmentFor != null) {
                      try {
                        final u = _users.firstWhere(
                          (u) => u.id == appointment.appointmentFor,
                        );
                        if (u.id.isNotEmpty) appointmentForUser = u;
                      } catch (_) {}
                    }

                    AppUser? createdByUser;
                    if (appointment.createdBy != null) {
                      try {
                        final u = _users.firstWhere(
                          (u) => u.id == appointment.createdBy,
                        );
                        if (u.id.isNotEmpty) createdByUser = u;
                      } catch (_) {}
                    }

                    return AppointmentCard(
                      appointment: appointment,
                      client: client,
                      appointmentForUser: appointmentForUser,
                      createdByUser: createdByUser,
                      onEdit: null,
                      onDelete: null,
                    );
                  }).toList(),
                );
              }),
              if (_canViewCalendar) const SizedBox(height: 32),

              // Tasks Section
              if (_canViewTasks) Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Pending Tasks',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  TextButton(
                    onPressed: _goToTasks,
                    child: Text(
                      'View All',
                      style: textTheme.labelLarge?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              if (_canViewTasks) const SizedBox(height: 16),
              if (_canViewTasks) DefaultTabController(
                length: _tabs.length,
                child: Container(
                  decoration: BoxDecoration(
                    color: colorScheme.outline.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: colorScheme.outline.withValues(alpha: 0.8),
                    ),
                  ),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(
                          top: 8,
                          left: 16,
                          right: 16,
                        ),
                        child: TabBar(
                          isScrollable: true,
                          tabAlignment: TabAlignment.start,
                          dividerColor: Colors.transparent,
                          overlayColor: WidgetStateProperty.all(
                            Colors.transparent,
                          ),
                          labelColor: colorScheme.primary,
                          unselectedLabelColor: colorScheme.onSurface
                              .withValues(alpha: 0.6),
                          indicatorColor: colorScheme.primary,
                          tabs: _tabs.map((tab) => Tab(text: tab)).toList(),
                          onTap: (index) {
                            setState(() {
                              _selectedTaskTabIndex = index;
                            });
                          },
                        ),
                      ),
                      _buildFilteredTasks().isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(16.0),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.task_alt_rounded,
                                      size: 48,
                                      color: colorScheme.primary
                                          .withValues(alpha: 0.3),
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      'No pending tasks found',
                                      style: textTheme.bodyMedium
                                          ?.copyWith(
                                            color: colorScheme.primary
                                                .withValues(alpha: 0.3),
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: _buildFilteredTasks().length,
                              padding: const EdgeInsets.all(16),
                              separatorBuilder: (_, index) => const SizedBox(height: 16),
                              itemBuilder: (context, index) {
                                final task = _buildFilteredTasks()[index];
                                final caseItem = _caseForTask(task.caseId);
                                final caseNames = caseItem == null
                                    ? const <String, String?>{}
                                    : _getCaseNames(caseItem);

                                final userAssignment = _assignedTasks
                                    .where((a) =>
                                        a.taskId == task.id &&
                                        a.assignedTo == _currentUserId)
                                    .toList();
                                final hasUserAssignment = userAssignment.isNotEmpty;
                                final assignment = hasUserAssignment ? userAssignment.first : null;

                                final isRedo = assignment?.redo ?? false;
                                final displayStatus = hasUserAssignment
                                    ? (assignment!.submitted ? 'Completed' : 'Pending')
                                    : _taskStatus(task.id);
                                final displayDueDate = hasUserAssignment
                                    ? assignment!.expectedSubmissionDate
                                    : (task.dueDate ?? _expectedDate(task.id));

                                return TaskCard(
                                  title: _taskTypeName(task.taskType),
                                  description: task.taskDetails,
                                  priority: task.taskPriority ?? 'Medium',
                                  dueDate: displayDueDate,
                                  assignee: _getUserName(task.taskCreatedBy),
                                  creatorId: task.taskCreatedBy,
                                  currentUserId: _currentUserId,
                                  caseId: caseItem?.caseNumber ?? 'N/A',
                                  applicantName: caseNames['applicant'],
                                  respondentName: caseNames['respondent'],
                                  courtProceeding: caseItem?.courtProceeding,
                                  initials: '',
                                  status: displayStatus,
                                  isCompleted: displayStatus.toLowerCase() == 'completed',
                                  isRedo: isRedo,
                                  assignedEmployees: _getEmployeeEntries(
                                    task.id,
                                  ),
                                  isSelected: false,
                                  onTap: () {},
                                );
                              },
                            ),
                    ],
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
