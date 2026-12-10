import 'dart:async';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:drift/drift.dart' hide Column;

import '../Common/add_task.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../Global/widgets/custom_dropdown.dart';
import '../../../database/database.dart';
import '../../../services/globals.dart';
import '../Common/assigned_employee_card.dart';
import '../Common/task_card.dart';
import '../Common/task_details.dart';
import '../../../Global/functions/user_permission.dart';
import '../../../Global/functions/home_tab_request.dart';
import '../../../Global/Components/permission_revoked_dialog.dart';
import '../../../database/sync_to_drift_and_subscribe.dart';

class TasksWeb extends StatefulWidget {
  const TasksWeb({super.key});

  @override
  State<TasksWeb> createState() => _TasksWebState();
}

class _TasksWebState extends State<TasksWeb> {
  final _searchController = TextEditingController();
  late FocusNode _searchFocusNode;

  final List<String> _statusFilters = const ['Pending', 'Completed'];

  String _selectedStatusFilter = 'Pending';
  int _selectedTabIndex = 0;
  String? _selectedTaskId;
  bool _isLoading = true;
  int _currentLimit = 20;
  bool _hasMore = true;
  bool _isLoadingMore = false;
  late ScrollController _taskListScrollController;

  List<AppTask> _tasks = [];
  List<AssignedTask> _assignedTasks = [];
  List<AppUser> _users = [];
  List<Case> _cases = [];
  List<Client> _clients = [];

  StreamSubscription? _tasksSub;
  StreamSubscription? _assignedTasksSub;
  StreamSubscription? _usersSub;
  StreamSubscription? _casesSub;
  StreamSubscription? _clientsSub;
  StreamSubscription? _permissionSub;

  Permission? _taskPermission;

  /// A task opened from global search. The list only loads the newest
  /// [_currentLimit] tasks, so an older task is added to it while it's the
  /// one being looked at.
  AppTask? _pinnedTask;
  StreamSubscription<AppTask?>? _pinnedTaskSub;
  String? _previousPermHash;
  bool _isRevocationDialogOpen = false;

  void _showRevocationDialog() {
    if (_isRevocationDialogOpen) return;
    _isRevocationDialogOpen = true;

    PermissionRevokedDialog.show(
      context,
      onReload: () {
        _isRevocationDialogOpen = false;
        selectedTabId.value = 'dashboard';
      },
    );
  }

  bool get _isAdmin {
    final user = Globals.userDetails;
    return user?.admin == true || user?.adminAdvocate == true;
  }

  String get _currentUserId => Globals.userDetails?.id ?? '';

  @override
  void initState() {
    super.initState();
    _searchFocusNode = FocusNode();
    _taskListScrollController = ScrollController();
    _taskListScrollController.addListener(_onTaskListScroll);
    selectedTabId.addListener(_handleTabChange);
    _initStreams();
    SectionFocusRequest.pending.addListener(_onFocusRequest);
    // Global search may have asked for a task before this page was built.
    _onFocusRequest();

    if (selectedTabId.value == 'tasks') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _searchFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    selectedTabId.removeListener(_handleTabChange);
    SectionFocusRequest.pending.removeListener(_onFocusRequest);
    _pinnedTaskSub?.cancel();
    _taskListScrollController.removeListener(_onTaskListScroll);
    _taskListScrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _tasksSub?.cancel();
    _assignedTasksSub?.cancel();
    _usersSub?.cancel();
    _casesSub?.cancel();
    _clientsSub?.cancel();
    _permissionSub?.cancel();
    super.dispose();
  }

  void _handleTabChange() {
    if (selectedTabId.value == 'tasks' && mounted) {
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && selectedTabId.value == 'tasks') {
          FocusScope.of(context).requestFocus(_searchFocusNode);
        }
      });
    }
  }

  void _onFocusRequest() {
    if (!mounted) return;
    final request = SectionFocusRequest.take('tasks');
    if (request != null) _focusTask(request.targetId);
  }

  /// Opens [taskId] (a pending task picked in global search): switches to the
  /// tab that lists it for this user, shows pending tasks and selects it.
  Future<void> _focusTask(String taskId) async {
    final db = AppDatabase.instance;
    final query = db.select(db.appTasks)
      ..where((t) => t.id.equals(taskId) & t.rowDeleted.equals(false));
    final task = await query.getSingleOrNull();
    if (!mounted || task == null) return;

    final myAssignment =
        await (db.select(db.assignedTasks)
              ..where(
                (a) =>
                    a.taskId.equals(taskId) &
                    a.rowDeleted.equals(false) &
                    a.assignedTo.equals(_currentUserId),
              )
              ..limit(1))
            .getSingleOrNull();
    if (!mounted) return;

    // Admins only have "Created Tasks" (index 0). Others: a task waiting on
    // them is under "Recived Task" (0); one they created is under
    // "Created Tasks" (1).
    var tabIndex = 0;
    if (!_isAdmin &&
        myAssignment?.pending != true &&
        task.taskCreatedBy == _currentUserId &&
        _tabs.length > 1) {
      tabIndex = 1;
    }

    _pinnedTaskSub?.cancel();
    _pinnedTask = task;
    _pinnedTaskSub = query.watchSingleOrNull().skip(1).listen((updated) {
      if (mounted) setState(() => _pinnedTask = updated);
    });

    _searchController.clear();
    setState(() {
      _selectedTabIndex = tabIndex;
      _selectedStatusFilter = 'Pending';
      _selectedTaskId = taskId;
    });
  }

  void _initStreams() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    // Only open and recent tasks come with the first download (partial
    // sync); the task list shows every task, so fetch the rest once. The
    // streams below fill in as the rows arrive.
    unawaited(SyncOnDemand.ensureAll('tasks'));

    final db = AppDatabase.instance;

    // Setup AppTasks Stream
    _setupTasksStream(firmId);

    // Setup AssignedTasks Stream
    _assignedTasksSub?.cancel();
    _assignedTasksSub =
        (db.select(db.assignedTasks)
              ..where(
                (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
            .watch()
            .listen((assigned) {
              if (mounted) {
                setState(() {
                  _assignedTasks = assigned;
                });
              }
            });

    // Setup Users Stream
    _usersSub?.cancel();
    _usersSub =
        (db.select(db.appUsers)..where(
              (u) => u.firmId.equals(firmId) & u.rowDeleted.equals(false),
            ))
            .watch()
            .listen((users) {
              if (mounted) {
                setState(() {
                  _users = users;
                });
              }
            });

    // Setup Cases Stream
    _casesSub?.cancel();
    _casesSub =
        (db.select(db.cases)..where(
              (c) => c.firmId.equals(firmId) & c.rowDeleted.equals(false),
            ))
            .watch()
            .listen((cases) {
              if (mounted) {
                setState(() {
                  _cases = cases;
                });
              }
            });

    // Setup Clients Stream
    _clientsSub?.cancel();
    _clientsSub =
        (db.select(db.clients)..where(
              (c) => c.firmId.equals(firmId) & c.rowDeleted.equals(false),
            ))
            .watch()
            .listen((clients) {
              if (mounted) {
                setState(() {
                  _clients = clients;
                });
              }
            });

    _permissionSub?.cancel();
    _permissionSub = watchUserPermission('tasks').listen((perm) {
      if (mounted) {
        setState(() {
          _taskPermission = perm;
        });

        final currentHash =
            '${perm.canView}|${perm.canViewAll}|${perm.canCreate}|${perm.canUpdate}|${perm.canDelete}|${perm.managesApproval}';
        final prevHash = _previousPermHash;
        _previousPermHash = currentHash;

        if (SyncToDriftAndSubscribe.isSyncing) return;
        if (Globals.userDetails == null) return;

        if (prevHash != null && prevHash != currentHash) {
          _showRevocationDialog();
        }
      }
    });
  }

  void _setupTasksStream(String firmId) {
    final db = AppDatabase.instance;
    _tasksSub?.cancel();
    _tasksSub =
        (db.select(db.appTasks)
              ..where(
                (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)])
              ..limit(_currentLimit))
            .watch()
            .listen((tasks) {
              if (mounted) {
                setState(() {
                  _tasks = tasks;
                  _isLoading = false;
                  _isLoadingMore = false;
                  _hasMore = tasks.length >= _currentLimit;
                });
              }
            });
  }

  void _onTaskListScroll() {
    if (!_hasMore || _isLoadingMore) return;
    if (_taskListScrollController.position.pixels >=
        _taskListScrollController.position.maxScrollExtent - 200) {
      _loadMoreTasks();
    }
  }

  void _loadMoreTasks() {
    if (!_hasMore || _isLoadingMore) return;
    _isLoadingMore = true;
    _currentLimit += 20;
    final firmId = Globals.firmDetails?.id;
    if (firmId != null) _setupTasksStream(firmId);
    setState(() {});
  }

  List<String> get _tabs {
    if (_isAdmin) return const ['Created Tasks'];

    final canCreate = _taskPermission?.hasCanCreate ?? false;
    if (canCreate) {
      return const ['Recived Task', 'Created Tasks'];
    } else {
      return const ['Recived Task'];
    }
  }

  List<AppTask> _buildFilteredTasks() {
    final search = _searchController.text.trim().toLowerCase();
    final isReceivedTab = !_isAdmin && _selectedTabIndex == 0;

    final pinned = _pinnedTask;
    final tasks = pinned == null || _tasks.any((t) => t.id == pinned.id)
        ? _tasks
        : [..._tasks, pinned];

    final base = tasks.where((task) {
      final assignees = _assignedTasks
          .where((a) => a.taskId == task.id)
          .toList();
      if (isReceivedTab) {
        return assignees.any((a) => a.assignedTo == _currentUserId);
      }
      if (_isAdmin) return true;
      return task.taskCreatedBy == _currentUserId;
    }).toList();

    final filteredByStatus = base.where((task) {
      if (isReceivedTab) {
        final assignment = _assignedTasks.firstWhere(
          (a) => a.taskId == task.id && a.assignedTo == _currentUserId,
          orElse: () =>
              _assignedTasks.first, // Should not happen given 'base' filtering
        );
        if (_selectedStatusFilter == 'Completed') {
          return assignment.submitted;
        }
        if (_selectedStatusFilter == 'Pending') {
          return assignment.pending;
        }
        return true;
      }

      final status = _taskStatus(task.id);
      if (_selectedStatusFilter == 'Completed') {
        return status == 'Completed';
      }
      if (_selectedStatusFilter == 'Pending') {
        return status != 'Completed';
      }
      return true;
    });

    return filteredByStatus.where((task) {
      if (search.isEmpty) return true;
      final type = _taskTypeName(task.taskType).toLowerCase();
      final details = (task.taskDetails ?? '').toLowerCase();
      final assignees = _assigneesForTask(
        task.id,
      ).map((u) => (u.name ?? '').toLowerCase()).join(' ');
      return type.contains(search) ||
          details.contains(search) ||
          assignees.contains(search) ||
          task.id.toLowerCase().contains(search);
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
    for (final caseItem in _cases) {
      if (caseItem.id == caseId) return caseItem;
    }
    return null;
  }

  Map<String, String?> _getCaseNames(Case caseItem) {
    final courtProceeding = caseItem.courtProceeding;
    String? applicantName;
    String? respondentName;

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

    return {'applicant': applicantName, 'respondent': respondentName};
  }

  List<AssignedTask> _assignedRowsForTask(String taskId) {
    return _assignedTasks.where((a) => a.taskId == taskId).toList();
  }

  List<AppUser> _assigneesForTask(String taskId) {
    final ids = _assignedRowsForTask(taskId).map((a) => a.assignedTo).toSet();
    return _users.where((u) => ids.contains(u.id)).toList();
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
    final rows = _assignedRowsForTask(
      taskId,
    ).where((r) => r.expectedSubmissionDate != null).toList();
    if (rows.isEmpty) return null;
    rows.sort(
      (a, b) => a.expectedSubmissionDate!.compareTo(b.expectedSubmissionDate!),
    );
    return rows.first.expectedSubmissionDate;
  }

  String _formatDueDate(DateTime? date) {
    if (date == null) return 'No submission date';
    return DateFormat('dd MMM yyyy, hh:mm a').format(date.toLocal());
  }

  List<AssignedEmployeeEntry> _getEmployeeEntries(String taskId) {
    final assignments = _assignedRowsForTask(taskId);
    return assignments.map((a) {
      final user = _users.firstWhere(
        (u) => u.id == a.assignedTo,
        orElse: () => AppUser(
          id: '',
          createdAt: DateTime.now(),
          rowDeleted: false,
          terminated: false,
          hasEnrolementNo: false,
          adminAdvocate: false,
          firmCreated: false,
          userDetailsCreated: false,
          employeeFirstLogin: false,
          emailVerifiedForEmp: false,
        ),
      );
      return AssignedEmployeeEntry(
        id: a.id,
        employeeId: user.id,
        userId: user.userId,
        name: user.name ?? 'Unknown',
        imageUrl: user.userImage,
        expectedSubmissionDate: a.expectedSubmissionDate != null
            ? DateFormat(
                'dd MMM yyyy, hh:mm a',
              ).format(a.expectedSubmissionDate!.toLocal())
            : null,
        submissionDate: a.actualSubmittedDate != null
            ? DateFormat(
                'dd MMM yyyy, hh:mm a',
              ).format(a.actualSubmittedDate!.toLocal())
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
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final filteredTasks = _buildFilteredTasks();
    final selectedTask = filteredTasks
        .where((t) => t.id == _selectedTaskId)
        .cast<AppTask?>()
        .firstWhere(
          (_) => true,
          orElse: () => filteredTasks.isNotEmpty ? filteredTasks.first : null,
        );
    final selectedTaskId = selectedTask?.id;
    final selectedAssignees = selectedTaskId == null
        ? <AssignedEmployeeEntry>[]
        : _getEmployeeEntries(selectedTaskId);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.task_alt_rounded,
                    size: 28,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Tasks',
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ],
              ),
              if (_isAdmin || (_taskPermission?.hasCanCreate ?? false))
                ElevatedButton.icon(
                  onPressed: () {
                    if (!Globals.checkInternetWithToast()) return;
                    if (AppBreakpoints.isCompact(context)) {
                      showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        useSafeArea: true,
                        isDismissible: false,
                        enableDrag: false,
                        backgroundColor: Colors.transparent,
                        builder: (context) => Padding(
                          padding: EdgeInsets.only(
                            bottom: MediaQuery.viewInsetsOf(context).bottom,
                          ),
                          child: AddTask(
                            onCreated: () {
                              if (!context.mounted) return;
                              Navigator.of(context).pop();
                              if (mounted) setState(() {});
                            },
                          ),
                        ),
                      );
                      return;
                    }
                    showGeneralDialog(
                      context: context,
                      barrierDismissible: true,
                      barrierLabel: 'Add Task',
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
                              child: AddTask(
                                onCreated: () {
                                  if (mounted) setState(() {});
                                  Navigator.pop(context);
                                },
                              ),
                            ),
                          ),
                        );
                      },
                      transitionBuilder:
                          (context, animation, secondaryAnimation, child) {
                            return SlideTransition(
                              position:
                                  Tween<Offset>(
                                    begin: const Offset(1.0, 0.0),
                                    end: Offset.zero,
                                  ).animate(
                                    CurvedAnimation(
                                      parent: animation,
                                      curve: Curves.easeInOutCubic,
                                    ),
                                  ),
                              child: child,
                            );
                          },
                    );
                  },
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
                    'New Task',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 1,
                  child: DefaultTabController(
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
                                  _selectedTabIndex = index;
                                  _selectedTaskId = null;
                                });
                              },
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                Expanded(
                                  child: CustomTextField(
                                    controller: _searchController,
                                    hintText:
                                        'Search tasks, assignees, task types...',
                                    showLeadingIcon: true,
                                    leadingIcon: CupertinoIcons.search,
                                    focusNode: _searchFocusNode,
                                    onChanged: (_) => setState(() {}),
                                    fillColor: colorScheme.primary.withValues(
                                      alpha: 0.05,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                SizedBox(
                                  width: 170,
                                  child: CustomDropdown<String>(
                                    value: _selectedStatusFilter,
                                    hintText: 'Status',
                                    items: _statusFilters
                                        .map(
                                          (e) => DropdownMenuItem<String>(
                                            value: e,
                                            child: Text(e),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: (val) {
                                      setState(() {
                                        _selectedStatusFilter =
                                            val ?? 'Pending';
                                      });
                                    },
                                    validate: false,
                                    isRequired: false,
                                    fillColor: colorScheme.primary.withValues(
                                      alpha: 0.05,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: _isLoading
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : filteredTasks.isEmpty
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 40),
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
                                            'No tasks found',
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
                                    controller: _taskListScrollController,
                                    padding: const EdgeInsets.only(
                                      left: 16,
                                      right: 16,
                                      bottom: 16,
                                    ),
                                    itemCount:
                                        filteredTasks.length +
                                        (_hasMore ? 1 : 0),
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(height: 16),
                                    itemBuilder: (context, index) {
                                      if (index == filteredTasks.length) {
                                        return _isLoadingMore
                                            ? const Padding(
                                                padding: EdgeInsets.all(16),
                                                child: Center(
                                                  child:
                                                      CircularProgressIndicator(),
                                                ),
                                              )
                                            : const SizedBox.shrink();
                                      }
                                      final task = filteredTasks[index];
                                      final isSelected =
                                          task.id ==
                                          (selectedTask?.id ?? _selectedTaskId);
                                      final caseItem = _caseForTask(
                                        task.caseId,
                                      );
                                      final caseNames = caseItem == null
                                          ? const <String, String?>{}
                                          : _getCaseNames(caseItem);

                                      // Find specific assignment for the logged-in user
                                      final userAssignment = _assignedTasks
                                          .where(
                                            (a) =>
                                                a.taskId == task.id &&
                                                a.assignedTo == _currentUserId,
                                          )
                                          .toList();
                                      final hasUserAssignment =
                                          userAssignment.isNotEmpty;
                                      final assignment = hasUserAssignment
                                          ? userAssignment.first
                                          : null;

                                      final isRedo = assignment?.redo ?? false;
                                      final displayStatus = hasUserAssignment
                                          ? (assignment!.submitted
                                                ? 'Completed'
                                                : 'Pending')
                                          : _taskStatus(task.id);
                                      final displayDueDate = hasUserAssignment
                                          ? assignment!.expectedSubmissionDate
                                          : (task.dueDate ??
                                                _expectedDate(task.id));

                                      return TaskCard(
                                        title: _taskTypeName(task.taskType),
                                        description: task.taskDetails,
                                        priority: task.taskPriority ?? 'Medium',
                                        dueDate: displayDueDate,
                                        assignee: _getUserName(
                                          task.taskCreatedBy,
                                        ),
                                        creatorId: task.taskCreatedBy,
                                        currentUserId: _currentUserId,
                                        caseId: caseItem?.caseNumber ?? 'N/A',
                                        applicantName: caseNames['applicant'],
                                        respondentName: caseNames['respondent'],
                                        courtProceeding:
                                            caseItem?.courtProceeding,
                                        initials: '',
                                        status: displayStatus,
                                        isCompleted:
                                            displayStatus.toLowerCase() ==
                                            'completed',
                                        isRedo: isRedo,
                                        assignedEmployees: _getEmployeeEntries(
                                          task.id,
                                        ),
                                        isSelected: isSelected,
                                        onTap: () {
                                          setState(
                                            () => _selectedTaskId = task.id,
                                          );
                                        },
                                      );
                                    },
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  flex: 1,
                  child: Container(
                    decoration: BoxDecoration(
                      color: colorScheme.outline.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: colorScheme.outline.withValues(alpha: 0.8),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.description_outlined,
                                color: colorScheme.tertiary,
                                size: 20,
                              ),
                              const SizedBox(width: 12),
                              Text(
                                'Task Details',
                                style: textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: selectedTask == null
                              ? Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.ads_click_outlined,
                                        size: 48,
                                        color: colorScheme.primary.withValues(
                                          alpha: 0.3,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        'No task selected',
                                        style: textTheme.bodyLarge?.copyWith(
                                          color: colorScheme.primary.withValues(
                                            alpha: 0.3,
                                          ),
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : SingleChildScrollView(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Builder(
                                      builder: (context) {
                                        final caseItem = _caseForTask(
                                          selectedTask.caseId,
                                        );
                                        final caseNames = caseItem == null
                                            ? const <String, String?>{}
                                            : _getCaseNames(caseItem);
                                        final assignments =
                                            _assignedRowsForTask(
                                              selectedTask.id,
                                            );
                                        final myAssignment = assignments
                                            .cast<AssignedTask?>()
                                            .firstWhere(
                                              (a) =>
                                                  a?.assignedTo ==
                                                  _currentUserId,
                                              orElse: () => null,
                                            );

                                        final userStatus = myAssignment != null
                                            ? (myAssignment.submitted
                                                  ? 'Completed'
                                                  : 'Pending')
                                            : _taskStatus(selectedTask.id);

                                        return TaskDetailsPanel(
                                          task: selectedTask,
                                          taskTypeName: _taskTypeName(
                                            selectedTask.taskType,
                                          ),
                                          status: _taskStatus(selectedTask.id),
                                          userStatus: userStatus,
                                          dueDateText: _formatDueDate(
                                            selectedTask.dueDate ??
                                                _expectedDate(selectedTask.id),
                                          ),
                                          createdBy: _users
                                              .firstWhere(
                                                (u) =>
                                                    u.id ==
                                                    selectedTask.taskCreatedBy,
                                                orElse: () => AppUser(
                                                  id: '',
                                                  createdAt: DateTime.now(),
                                                  rowDeleted: false,
                                                  terminated: false,
                                                  hasEnrolementNo: false,
                                                  adminAdvocate: false,
                                                  firmCreated: false,
                                                  userDetailsCreated: false,
                                                  employeeFirstLogin: false,
                                                  emailVerifiedForEmp: false,
                                                ),
                                              )
                                              .name,
                                          assignees: selectedAssignees,
                                          caseItem: caseItem,
                                          applicantName: caseNames['applicant'],
                                          respondentName:
                                              caseNames['respondent'],
                                          currentUserId: _currentUserId,
                                          creatorUserId: _users
                                              .firstWhere(
                                                (u) =>
                                                    u.id ==
                                                    selectedTask.taskCreatedBy,
                                                orElse: () => AppUser(
                                                  id: '',
                                                  createdAt: DateTime.now(),
                                                  rowDeleted: false,
                                                  terminated: false,
                                                  hasEnrolementNo: false,
                                                  adminAdvocate: false,
                                                  firmCreated: false,
                                                  userDetailsCreated: false,
                                                  employeeFirstLogin: false,
                                                  emailVerifiedForEmp: false,
                                                ),
                                              )
                                              .userId,
                                          isOverallCompleted:
                                              assignments.isNotEmpty &&
                                              assignments.every(
                                                (a) => a.submitted,
                                              ),
                                          isUserCompleted:
                                              myAssignment?.submitted ?? false,
                                          isUserRedo:
                                              myAssignment?.redo ?? false,
                                          onUpdated: () {
                                            if (mounted) {
                                              setState(() {});
                                            }
                                          },
                                        );
                                      },
                                    ),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
