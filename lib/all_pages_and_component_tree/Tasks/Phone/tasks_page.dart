import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../services/globals.dart';
import '../Common/task_card.dart';
import '../Common/assigned_employee_card.dart';
import '../Common/add_task.dart';
import 'task_details_phone.dart';
import '../../../database/database.dart';
import '../../../Global/functions/user_permission.dart';
import '../../../Global/Components/permission_revoked_dialog.dart';
import '../../../database/sync_to_drift_and_subscribe.dart';
import 'package:drift/drift.dart' hide Column;

class TasksPage extends StatefulWidget {
  const TasksPage({super.key});

  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> {
  final _searchController = TextEditingController();
  final List<String> _statusFilters = ['Pending', 'Completed'];
  String _selectedStatusFilter = 'Pending';
  bool _isLoading = true;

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

  List<String> get _tabs {
    if (_isAdmin) return const ['Created Tasks'];

    final canCreate = _taskPermission?.hasCanCreate ?? false;
    if (canCreate) {
      return const ['Recived Task', 'Created Tasks'];
    } else {
      return const ['Recived Task'];
    }
  }

  @override
  void initState() {
    super.initState();
    _initStreams();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _tasksSub?.cancel();
    _assignedTasksSub?.cancel();
    _usersSub?.cancel();
    _casesSub?.cancel();
    _clientsSub?.cancel();
    _permissionSub?.cancel();
    super.dispose();
  }

  void _initStreams() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    // Only open and recent tasks come with the first download (partial
    // sync); the task list shows every task, so fetch the rest once. The
    // streams below fill in as the rows arrive.
    unawaited(SyncOnDemand.ensureAll('tasks'));

    final db = AppDatabase.instance;

    _tasksSub?.cancel();
    _tasksSub =
        (db.select(db.appTasks)
              ..where(
                (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
            .watch()
            .listen((tasks) {
              if (mounted) {
                setState(() {
                  _tasks = tasks;
                  _isLoading = false;
                });
              }
            });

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
            ? _formatDate(a.expectedSubmissionDate!)
            : null,
        submissionDate: a.actualSubmittedDate != null
            ? _formatDate(a.actualSubmittedDate!)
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

  String _formatDate(DateTime date) {
    return '${date.day.toString().padLeft(2, '0')} ${_monthName(date.month)} ${date.year}, ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  String _monthName(int month) {
    const months = [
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
    return months[month - 1];
  }

  List<AppTask> _buildFilteredTasksForTab(bool isReceivedTab) {
    final search = _searchController.text.trim().toLowerCase();

    final base = _tasks.where((task) {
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
          orElse: () => _assignedTasks.first,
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

  Widget _buildTasksList({required bool isReceivedTab}) {
    final filteredTasks = _buildFilteredTasksForTab(isReceivedTab);

    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (filteredTasks.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.task_alt_rounded,
              size: 48,
              color: Theme.of(
                context,
              ).colorScheme.primary.withValues(alpha: 0.3),
            ),
            const SizedBox(height: 16),
            Text(
              'No tasks found',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(
                  context,
                ).colorScheme.primary.withValues(alpha: 0.3),
              ),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 80),
      itemCount: filteredTasks.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final task = filteredTasks[index];
        final caseItem = _caseForTask(task.caseId);
        final caseNames = caseItem == null
            ? const <String, String?>{}
            : _getCaseNames(caseItem);

        final userAssignment = _assignedTasks
            .where((a) => a.taskId == task.id && a.assignedTo == _currentUserId)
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
          assignedEmployees: _getEmployeeEntries(task.id),
          onTap: () {
            TaskDetailsBottomSheet.show(
              context,
              task: task,
              taskTypeName: _taskTypeName(task.taskType),
              status: displayStatus,
              userStatus: displayStatus,
              dueDateText: displayDueDate != null
                  ? '${displayDueDate.day}/${displayDueDate.month}/${displayDueDate.year}'
                  : 'N/A',
              createdBy: _getUserName(task.taskCreatedBy),
              assignees: _getEmployeeEntries(task.id),
              caseItem: caseItem,
              applicantName: caseNames['applicant'],
              respondentName: caseNames['respondent'],
              currentUserId: _currentUserId,
              creatorUserId: _users
                  .where((u) => u.id == task.taskCreatedBy)
                  .firstOrNull
                  ?.userId,
              isOverallCompleted: displayStatus.toLowerCase() == 'completed',
              isUserCompleted: hasUserAssignment
                  ? assignment!.submitted
                  : false,
              isRedo: isRedo,
              onUpdated: () {
                if (mounted) setState(() {});
              },
            );
          },
        );
      },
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
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          centerTitle: false,
          title: Text(
            'Tasks',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
        body: DefaultTabController(
          length: _tabs.length,
          child: Column(
            children: [
              // Tab Bar
              if (_tabs.length > 1)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TabBar(
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    dividerColor: Colors.transparent,
                    overlayColor: WidgetStateProperty.all(Colors.transparent),
                    labelColor: colorScheme.primary,
                    unselectedLabelColor: colorScheme.onSurface.withValues(
                      alpha: 0.6,
                    ),
                    indicatorColor: colorScheme.primary,
                    tabs: _tabs.map((tab) => Tab(text: tab)).toList(),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(top: 12, left: 20, bottom: 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _tabs.isNotEmpty ? _tabs.first : '',
                      style: textTheme.titleSmall?.copyWith(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 16),

              // Search Bar
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: CustomTextField(
                  controller: _searchController,
                  hintText: 'Search tasks, assignees, task types...',
                  showLeadingIcon: true,
                  leadingIcon: CupertinoIcons.search,
                  fillColor: colorScheme.primary.withValues(alpha: 0.05),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(height: 16),

              // Status Filter Chips
              SizedBox(
                height: 40,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: _statusFilters.length,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemBuilder: (context, index) {
                    final isSelected =
                        _selectedStatusFilter == _statusFilters[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: FilterChip(
                        label: Text(
                          _statusFilters[index],
                          style: textTheme.labelMedium?.copyWith(
                            color: isSelected
                                ? colorScheme.onPrimary
                                : colorScheme.onSurface.withValues(alpha: 0.7),
                          ),
                        ),
                        selected: isSelected,
                        onSelected: (bool selected) {
                          setState(() {
                            _selectedStatusFilter = _statusFilters[index];
                          });
                        },
                        backgroundColor: colorScheme.surface,
                        selectedColor: colorScheme.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: BorderSide(
                            color: isSelected
                                ? colorScheme.primary
                                : colorScheme.outline.withValues(alpha: 0.5),
                          ),
                        ),
                        showCheckmark: false,
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),

              // Tasks List
              Expanded(
                child: _tabs.length > 1
                    ? TabBarView(
                        children: [
                          _buildTasksList(isReceivedTab: true),
                          _buildTasksList(isReceivedTab: false),
                        ],
                      )
                    : _buildTasksList(isReceivedTab: !_isAdmin),
              ),
            ],
          ),
        ),
        floatingActionButton: AnimatedScale(
          scale: MediaQuery.of(context).viewInsets.bottom > 100 ? 0.0 : 1.0,
          duration: const Duration(milliseconds: 250),
          curve: Curves.fastOutSlowIn,
          child: (_isAdmin || (_taskPermission?.hasCanCreate ?? false))
              ? FloatingActionButton.extended(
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
                        builder: (context) {
                          final bottomInset = MediaQuery.of(
                            context,
                          ).viewInsets.bottom;
                          return Padding(
                            padding: EdgeInsets.only(bottom: bottomInset),
                            child: Center(
                              child: AddTask(
                                onCreated: () {
                                  Navigator.of(context).pop();
                                },
                              ),
                            ),
                          );
                        },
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
                                  if (!context.mounted) return;
                                  Navigator.of(context).pop();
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
                                    begin: const Offset(1, 0),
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
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.onPrimary,
                  icon: const Icon(Icons.add),
                  label: const Text('New Task'),
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}
