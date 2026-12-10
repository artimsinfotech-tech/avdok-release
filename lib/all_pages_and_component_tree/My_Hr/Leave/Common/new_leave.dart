import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import 'package:drift/drift.dart' hide Column;
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/Components/adaptive_profile_avatar.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/functions/salary_helpers.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../People/Leave/Common/add_or_edit_leave_config.dart';

void showNewLeaveSheet(
  BuildContext context, {
  AppUser? employee,
  Leave? leave,
  bool edit = false,
  VoidCallback? onCreated,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => FractionallySizedBox(
      heightFactor: 1,
      child: NewLeave(
        asBottomSheet: true,
        employee: employee,
        leave: leave,
        edit: edit,
        onCreated: onCreated,
      ),
    ),
  );
}

class NewLeave extends StatefulWidget {
  final VoidCallback? onCreated;
  final Leave? leave;
  final bool edit;
  final AppUser? employee;
  final bool asBottomSheet;

  const NewLeave({
    super.key,
    this.onCreated,
    this.leave,
    this.edit = false,
    this.employee,
    this.asBottomSheet = false,
  });

  @override
  State<NewLeave> createState() => _NewLeaveState();
}

class _NewLeaveState extends State<NewLeave> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _detailsController = TextEditingController();
  final TextEditingController _numberOfDaysController = TextEditingController();

  String? _selectedLeaveType;
  DateTime? _fromDate;
  DateTime? _uptoDate;
  bool _isSaving = false;
  late TextEditingController _fromDateController;
  late TextEditingController _uptoDateController;

  // leave_type rows (id → name)
  Map<String, String> _leaveTypeNames = {};
  // leave_package rows for current FY, keyed by leaveTypeId
  Map<String, LeavePackage> _packageByTypeId = {};
  // leave type IDs visible in the dropdown (have a package + user assigned)
  List<String> _leaveTypes = [];

  List<Leave> _myLeaves = [];
  StreamSubscription? _leaveTypeSub;
  StreamSubscription? _packagesSub;
  StreamSubscription? _myLeavesSub;
  StreamSubscription<AppUser?>? _employeeSub;
  StreamSubscription<PerEmpSalaryData?>? _salarySub;
  AppUser? _watchedEmployee;
  bool _hasSalary = false;
  bool _canCreateLeaveConfig = false;

  bool get _isAdminMode => widget.employee != null;
  AppUser? get _targetEmployee => _watchedEmployee ?? widget.employee;
  String? get _effectiveUserId =>
      _isAdminMode ? _targetEmployee?.id : Globals.userDetails?.id;

  String get _currentFY {
    final now = DateTime.now();
    final startYear = FinancialYear.current.startYearOf(now);
    return FinancialYear.current.label(startYear);
  }

  @override
  void initState() {
    super.initState();
    if (widget.edit && widget.leave != null) {
      _detailsController.text = widget.leave!.leaveDetails ?? '';
      _selectedLeaveType = widget.leave!.leaveTypeId;
      _fromDate = widget.leave!.fromDate;
      _uptoDate = widget.leave!.uptoDate;
      _numberOfDaysController.text =
          widget.leave!.numberOfDays?.toInt().toString() ?? '';
    }
    _fromDateController = TextEditingController(
      text: _fromDate != null
          ? DateFormat('dd MMM yyyy').format(_fromDate!)
          : '',
    );
    _uptoDateController = TextEditingController(
      text: _uptoDate != null
          ? DateFormat('dd MMM yyyy').format(_uptoDate!)
          : '',
    );
    if (_isAdminMode) {
      _watchEmployee();
      _checkLeaveConfigPermission();
    }
    _watchSalary();
    _initLeaveTypeStream();
    _initPackageStream();
    _initMyLeavesStream();
  }

  @override
  void didUpdateWidget(covariant NewLeave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.employee?.id != widget.employee?.id) {
      _employeeSub?.cancel();
      _watchedEmployee = null;
      if (_isAdminMode) _watchEmployee();
      _watchSalary();
      _initPackageStream();
      _initMyLeavesStream();
    }
  }

  /// The "Add Leave" shortcut inside the leave type dropdown is only offered
  /// when an admin/manager opens this form for an employee (People → Leave),
  /// and only if they are allowed to create leave configs.
  Future<void> _checkLeaveConfigPermission() async {
    final user = Globals.userDetails;
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;
    if (isAdmin) {
      if (mounted) setState(() => _canCreateLeaveConfig = true);
      return;
    }
    final permission = await userPermission('leave_package');
    if (mounted) {
      setState(() => _canCreateLeaveConfig = permission.hasCanCreate);
    }
  }

  Future<void> _openAddLeaveConfig() async {
    if (!Globals.checkInternetWithToast()) return;
    // Packages are watched via a Drift stream, so a newly created config that
    // matches this employee appears in the dropdown without any refresh.
    if (widget.asBottomSheet) {
      await showAddNewLeaveSheet(context, fyYear: _currentFY);
    } else {
      await showAddNewLeaveDialog(context, fyYear: _currentFY);
    }
  }

  void _watchSalary() {
    _salarySub?.cancel();
    final firmId = Globals.firmDetails?.id;
    final userId = _effectiveUserId;
    if (firmId == null || userId == null || userId.isEmpty) {
      if (mounted) setState(() => _hasSalary = false);
      return;
    }
    final db = AppDatabase.instance;
    _salarySub =
        (db.select(db.perEmpSalary)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.employeeId.equals(userId) &
                  t.rowDeleted.equals(false),
            ))
            .watchSingleOrNull()
            .listen((salaryRow) {
              if (!mounted) return;
              final hasSalary = isEmployeeSalaryConfigured(salaryRow);
              if (_hasSalary != hasSalary) {
                setState(() {
                  _hasSalary = hasSalary;
                  _rebuildDropdown();
                });
              }
            });
  }

  void _watchEmployee() {
    final employeeId = widget.employee?.id;
    if (employeeId == null) return;

    final db = AppDatabase.instance;
    _employeeSub =
        (db.select(db.appUsers)..where((t) => t.id.equals(employeeId)))
            .watchSingleOrNull()
            .listen((employee) {
              if (!mounted) return;
              setState(() => _watchedEmployee = employee);
            });
  }

  void _initLeaveTypeStream() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final db = AppDatabase.instance;
    _leaveTypeSub =
        (db.select(db.leaveTypes)
              ..where((t) => t.firmId.equals(firmId))
              ..where((t) => t.rowDeleted.equals(false))
              ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
            .watch()
            .listen((rows) {
              if (!mounted) return;
              final names = <String, String>{
                for (final lt in rows)
                  if (lt.leaveName != null) lt.id: lt.leaveName!,
              };
              setState(() {
                _leaveTypeNames = names;
                _rebuildDropdown();
              });
            });
  }

  void _initPackageStream() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final userId = _effectiveUserId;
    final fy = _currentFY;
    final db = AppDatabase.instance;
    _packagesSub?.cancel();
    _packagesSub =
        (db.select(db.leavePackages)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.fyYear.equals(fy) &
                  t.rowDeleted.equals(false),
            ))
            .watch()
            .listen((rows) {
              if (!mounted) return;
              final byTypeId = <String, LeavePackage>{};
              for (final pkg in rows) {
                if (pkg.leaveTypeId == null) continue;
                // Eligibility check: assignedToAll or userId in customAssignedTo
                if (!pkg.assignedToAll && userId != null) {
                  try {
                    final ids = List<String>.from(
                      jsonDecode(pkg.customAssignedTo) as List,
                    );
                    if (!ids.contains(userId)) continue;
                  } catch (_) {
                    continue;
                  }
                }
                byTypeId[pkg.leaveTypeId!] = pkg;
              }
              setState(() {
                _packageByTypeId = byTypeId;
                _rebuildDropdown();
              });
            });
  }

  void _rebuildDropdown() {
    final ids = _packageByTypeId.keys.where((id) {
      if (!_leaveTypeNames.containsKey(id)) return false;
      final pkg = _packageByTypeId[id];
      // If employee salary is not set, hide leave types whose package deducts money.
      if (!_hasSalary && pkg?.deductMoney == true) return false;
      return true;
    }).toList();
    // preserve selected type even if it's no longer in the list (edit mode)
    if (_selectedLeaveType != null && !ids.contains(_selectedLeaveType)) {
      if (widget.edit) {
        ids.insert(0, _selectedLeaveType!);
      } else {
        _selectedLeaveType = null;
      }
    }
    _leaveTypes = ids;
  }

  void _initMyLeavesStream() {
    final userId = _effectiveUserId;
    if (userId == null) return;
    final db = AppDatabase.instance;
    _myLeavesSub?.cancel();
    _myLeavesSub =
        (db.select(db.leaves)
              ..where((t) => t.appliedById.equals(userId))
              ..where((t) => t.rowDeleted.equals(false)))
            .watch()
            .listen((leaves) {
              if (mounted) setState(() => _myLeaves = leaves);
            });
  }

  LeavePackage? get _selectedPackage =>
      _selectedLeaveType != null ? _packageByTypeId[_selectedLeaveType!] : null;

  int _usedDays(String leaveTypeId) {
    final pkg = _packageByTypeId[leaveTypeId];
    final now = DateTime.now();
    return _myLeaves
        .where((l) {
          if (l.status != 'Approved') return false;
          if (l.leaveTypeId != leaveTypeId) return false;
          if (l.fromDate == null) return false;
          if (pkg?.monthlyCap == true) {
            return l.fromDate!.year == now.year &&
                l.fromDate!.month == now.month;
          } else {
            final startYear = FinancialYear.current.startYearOf(now);
            final fyStart = FinancialYear.current.firstDay(startYear);
            final fyEnd = FinancialYear.current.lastMoment(startYear);
            return !l.fromDate!.isBefore(fyStart) &&
                !l.fromDate!.isAfter(fyEnd);
          }
        })
        .fold<int>(0, (sum, l) => sum + (l.numberOfDays?.toInt() ?? 1));
  }

  bool _dateConflicts(DateTime date) {
    final dateOnly = DateTime(date.year, date.month, date.day);
    for (final l in _myLeaves) {
      if (l.id == widget.leave?.id) continue;
      final s = l.status ?? '';
      if (s != 'Approved' && s != 'Pending') continue;
      if (l.fromDate == null || l.uptoDate == null) continue;
      final from = DateTime(
        l.fromDate!.year,
        l.fromDate!.month,
        l.fromDate!.day,
      );
      final upto = DateTime(
        l.uptoDate!.year,
        l.uptoDate!.month,
        l.uptoDate!.day,
      );
      if (!dateOnly.isBefore(from) && !dateOnly.isAfter(upto)) return true;
    }
    return false;
  }

  Leave? _rangeConflict(DateTime from, DateTime upto) {
    final f = DateTime(from.year, from.month, from.day);
    final u = DateTime(upto.year, upto.month, upto.day);
    for (final l in _myLeaves) {
      if (l.id == widget.leave?.id) continue;
      final s = l.status ?? '';
      if (s != 'Approved' && s != 'Pending') continue;
      if (l.fromDate == null || l.uptoDate == null) continue;
      final lf = DateTime(l.fromDate!.year, l.fromDate!.month, l.fromDate!.day);
      final lu = DateTime(l.uptoDate!.year, l.uptoDate!.month, l.uptoDate!.day);
      if (f.isAfter(lu) || u.isBefore(lf)) continue;
      return l;
    }
    return null;
  }

  @override
  void dispose() {
    _employeeSub?.cancel();
    _salarySub?.cancel();
    _leaveTypeSub?.cancel();
    _packagesSub?.cancel();
    _myLeavesSub?.cancel();
    _detailsController.dispose();
    _numberOfDaysController.dispose();
    _fromDateController.dispose();
    _uptoDateController.dispose();
    super.dispose();
  }

  bool _checkHasChanges() {
    final initialDetails = widget.edit
        ? (widget.leave?.leaveDetails ?? '')
        : '';
    final initialType = widget.edit ? widget.leave?.leaveTypeId : null;
    final initialFrom = widget.edit ? widget.leave?.fromDate : null;
    final initialUpto = widget.edit ? widget.leave?.uptoDate : null;
    final initialDays = widget.edit ? (widget.leave?.numberOfDays ?? 0.0) : 0.0;

    if (_detailsController.text.trim() != initialDetails) return true;
    if (_selectedLeaveType != initialType) return true;
    if (_fromDate != initialFrom) return true;
    if (_uptoDate != initialUpto) return true;
    if ((double.tryParse(_numberOfDaysController.text) ?? 0.0) != initialDays) {
      return true;
    }
    return false;
  }

  Future<void> _pickDate({required bool isFrom}) async {
    if (isFrom) {
      final pkg = _selectedPackage;
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final firstDate = (pkg?.allowPastDate == true)
          ? () {
              final fyStartYear = FinancialYear.current.startYearOf(now);
              return FinancialYear.current.firstDay(fyStartYear);
            }()
          : today;
      final picked = await showDatePicker(
        context: context,
        initialDate: _fromDate != null && !_fromDate!.isBefore(firstDate)
            ? _fromDate!
            : firstDate,
        firstDate: firstDate,
        lastDate: DateTime(2100),
      );
      if (picked != null) {
        if (_dateConflicts(picked)) {
          if (mounted) {
            ToastService.show(
              'This date overlaps with an existing leave',
              type: ToastType.error,
            );
          }
          return;
        }
        setState(() {
          _fromDate = picked;
          _fromDateController.text = DateFormat('dd MMM yyyy').format(picked);
          if (_uptoDate != null && _uptoDate!.isBefore(_fromDate!)) {
            _uptoDate = _fromDate;
            _uptoDateController.text = _fromDateController.text;
          }
          _autoCalculateDays();
        });
      }
    } else {
      if (_fromDate == null) return;
      final pkg = _selectedPackage;
      final cap = (pkg?.monthlyCap == true && pkg?.maxMonthlyCap != null)
          ? int.tryParse(pkg!.maxMonthlyCap!)
          : pkg?.numberOfDays?.toInt();
      final used = _selectedLeaveType != null
          ? _usedDays(_selectedLeaveType!)
          : 0;
      final left = cap != null ? (cap - used).clamp(0, cap) : null;
      final lastDate = (left != null && left > 0)
          ? _fromDate!.add(Duration(days: left - 1))
          : DateTime(2100);

      final picked = await showDatePicker(
        context: context,
        initialDate: _uptoDate != null && !_uptoDate!.isBefore(_fromDate!)
            ? _uptoDate!
            : _fromDate!,
        firstDate: _fromDate!,
        lastDate: lastDate,
      );
      if (picked != null) {
        final conflict = _rangeConflict(_fromDate!, picked);
        if (conflict != null) {
          if (mounted) {
            final fmt = DateFormat('dd MMM yyyy');
            final cf = conflict.fromDate != null
                ? fmt.format(conflict.fromDate!)
                : '';
            final cu = conflict.uptoDate != null
                ? fmt.format(conflict.uptoDate!)
                : '';
            ToastService.show(
              'Date range overlaps with existing ${_leaveTypeNames[conflict.leaveTypeId] ?? conflict.leaveTypeId ?? 'leave'} ($cf – $cu)',
              type: ToastType.error,
            );
          }
          return;
        }
        setState(() {
          _uptoDate = picked;
          _uptoDateController.text = DateFormat('dd MMM yyyy').format(picked);
          _autoCalculateDays();
        });
      }
    }
  }

  void _autoCalculateDays() {
    if (_fromDate != null && _uptoDate != null) {
      final diff = _uptoDate!.difference(_fromDate!).inDays + 1;
      _numberOfDaysController.text = diff.toString();
    }
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;
    if (!_formKey.currentState!.validate()) return;
    if (_selectedLeaveType == null) return;
    if (_fromDate == null) return;
    if (_uptoDate == null) return;

    if (widget.edit && !_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }

    if (!_hasSalary && _selectedPackage?.deductMoney == true) {
      ToastService.show(
        "Salary is not set, so money-deducting leave cannot be applied. First configure salary from the payroll.",
        type: ToastType.error,
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) throw Exception('Firm ID not found');

      final targetEmployeeId = _effectiveUserId;
      if (targetEmployeeId == null) throw Exception('Employee ID not found');

      final id = widget.leave?.id ?? const Uuid().v4();
      final details = _detailsController.text.trim();
      final numberOfDays = double.tryParse(_numberOfDaysController.text) ?? 0.0;
      final user = Globals.userDetails;
      final packageId = _selectedPackage?.id;

      SyncOp op;

      if (widget.edit) {
        op = SyncOp(
          tableName: 'leaves',
          type: SyncType.update,
          description:
              'Updated leave: ${_leaveTypeNames[_selectedLeaveType] ?? _selectedLeaveType}',
          data: {
            'id': id,
            'leave_details': details,
            'leave_type_id': _selectedLeaveType,
            'leave_package_id': packageId,
            'number_of_days': numberOfDays,
            'from_date': _fromDate!.toIso8601String(),
            'upto_date': _uptoDate!.toIso8601String(),
          },
        );

        await LocalToCloud.syncData(
          context: context,
          ops: [op],
          onPop: () {
            ToastService.show(
              'Leave updated successfully',
              type: ToastType.success,
            );
            widget.onCreated?.call();
            if (widget.onCreated == null &&
                mounted &&
                Navigator.canPop(context)) {
              Navigator.pop(context);
            }
          },
        );
      } else {
        op = SyncOp(
          tableName: 'leaves',
          type: SyncType.insert,
          action: _isAdminMode ? 'create' : 'apply',
          description: _isAdminMode
              ? 'Created leave for ${_targetEmployee?.name ?? 'Employee'}: ${_leaveTypeNames[_selectedLeaveType] ?? _selectedLeaveType}'
              : 'Applied for ${_leaveTypeNames[_selectedLeaveType] ?? _selectedLeaveType}',
          data: {
            'id': id,
            'leave_details': details,
            'leave_type_id': _selectedLeaveType,
            'leave_package_id': packageId,
            'number_of_days': numberOfDays,
            'from_date': _fromDate!.toIso8601String(),
            'upto_date': _uptoDate!.toIso8601String(),
            'status': _isAdminMode ? 'Approved' : 'Pending',
            if (_isAdminMode)
              'approved_or_denied_by_id': Globals.userDetails?.id,
            'applied_by_id': targetEmployeeId,
            'firm_id': firmId,
          },
        );

        if (!mounted) return;
        final List<SyncOp> notificationOps;
        if (_isAdminMode) {
          final employeeAuthId = _targetEmployee?.userId;
          notificationOps =
              (employeeAuthId != null && employeeAuthId.isNotEmpty)
              ? [
                  SyncOp(
                    tableName: 'notifications',
                    type: SyncType.insert,
                    description: 'Leave added notification',
                    data: {
                      'id': const Uuid().v4(),
                      'title': 'Leave Approved',
                      'text':
                          '${user?.name ?? 'Admin'} has added an approved ${_leaveTypeNames[_selectedLeaveType] ?? _selectedLeaveType} leave for you.',
                      'send_to': [employeeAuthId],
                      'route_page': 'my_hr_leave',
                    },
                  ),
                ]
              : <SyncOp>[];
        } else {
          final recipientIds = await getApprovalRecipients('leave');
          if (!mounted) return;
          notificationOps = recipientIds.isEmpty
              ? <SyncOp>[]
              : [
                  SyncOp(
                    tableName: 'notifications',
                    type: SyncType.insert,
                    description: 'Leave application notification',
                    data: {
                      'id': const Uuid().v4(),
                      'title': 'New Leave Application',
                      'text':
                          '${user?.name ?? 'An employee'} has applied for ${_leaveTypeNames[_selectedLeaveType] ?? _selectedLeaveType}.',
                      'send_to': recipientIds,
                      'route_page': 'people_leave',
                    },
                  ),
                ];
        }

        await LocalToCloud.syncData(
          ops: [op, ...notificationOps],
          popOnSuccess: false,
          onPop: () {
            ToastService.show(
              _isAdminMode
                  ? 'Leave added successfully'
                  : 'Leave applied successfully',
              type: ToastType.success,
            );
            widget.onCreated?.call();
            if (widget.onCreated == null &&
                mounted &&
                Navigator.canPop(context)) {
              Navigator.pop(context);
            }
          },
        );
      }
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to save leave: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final asSheet = widget.asBottomSheet;
    final asDrawer = !AppBreakpoints.isCompact(context) && !asSheet;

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
          message: widget.edit
              ? 'Are you sure you want to discard this leave modification? All entered data will be lost.'
              : _isAdminMode
              ? 'Are you sure you want to discard this leave? All entered data will be lost.'
              : 'Are you sure you want to discard this leave application? All entered data will be lost.',
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        child: Container(
          width: asDrawer ? 500 : double.infinity,
          constraints: BoxConstraints(
            maxWidth: asDrawer ? 500 : double.infinity,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: asDrawer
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
              // Drag handle when presented as a phone bottom sheet.
              if (widget.asBottomSheet)
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(top: 10, bottom: 2),
                    decoration: BoxDecoration(
                      color: colorScheme.onSurfaceVariant.withValues(
                        alpha: 0.4,
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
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
                            widget.edit
                                ? Icons.edit_calendar_outlined
                                : Icons.beach_access_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          widget.edit
                              ? 'Edit Leave'
                              : _isAdminMode
                              ? 'Add Leave'
                              : 'Apply Leave',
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
                          message: widget.edit
                              ? 'Are you sure you want to discard this leave modification? All entered data will be lost.'
                              : _isAdminMode
                              ? 'Are you sure you want to discard this leave? All entered data will be lost.'
                              : 'Are you sure you want to discard this leave application? All entered data will be lost.',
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

              // Body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_isAdminMode && _targetEmployee != null) ...[
                          CustomDropdown<String>(
                            value: _targetEmployee!.id,
                            title: 'Employee',
                            hintText: 'Select employee',
                            isRequired: true,
                            readOnly: true,
                            fillColor: colorScheme.outline.withValues(
                              alpha: 0.8,
                            ),
                            items: [
                              DropdownMenuItem<String>(
                                value: _targetEmployee!.id,
                                child: Row(
                                  children: [
                                    AdaptiveProfileAvatar(
                                      imageUrl: _targetEmployee!.userImage,
                                      name: _targetEmployee!.name ?? '?',
                                      radius: 12,
                                      borderWidth: 1,
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        _targetEmployee!.name ?? 'Unknown',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            onChanged: (_) {},
                          ),
                          const SizedBox(height: 16),
                        ],
                        CustomDropdown<String>(
                          value: _selectedLeaveType,
                          title: 'Leave Packages',
                          hintText: 'Select leave type',
                          isRequired: true,
                          showAddButton: _isAdminMode && _canCreateLeaveConfig,
                          addButtonText: 'Add Leave Package',
                          addButtonIcon: Icons.add_circle_outline_rounded,
                          requireConfirmation: false,
                          onAddPressed: _openAddLeaveConfig,
                          items: _leaveTypes.map((id) {
                            return DropdownMenuItem<String>(
                              value: id,
                              child: Text(_leaveTypeNames[id] ?? id),
                            );
                          }).toList(),
                          onChanged: (value) {
                            setState(() => _selectedLeaveType = value);
                          },
                        ),

                        // Balance badge
                        if (_selectedLeaveType != null &&
                            _selectedPackage != null) ...[
                          const SizedBox(height: 8),
                          Builder(
                            builder: (context) {
                              final pkg = _selectedPackage!;
                              final total = pkg.numberOfDays?.toInt() ?? 0;
                              final used = _usedDays(_selectedLeaveType!);
                              final left = (total - used).clamp(0, total);
                              final color = left == 0
                                  ? colorScheme.error
                                  : left <= 2
                                  ? Colors.orange
                                  : Colors.green;
                              return Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: color.withValues(alpha: 0.3),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.event_available_outlined,
                                          size: 14,
                                          color: color,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '$left of $total days left',
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                                color: color,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '($used used)',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colorScheme.onSurface.withValues(
                                        alpha: 0.5,
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ],
                        const SizedBox(height: 16),

                        Row(
                          children: [
                            Expanded(
                              child: CustomTextField(
                                controller: _fromDateController,
                                title: 'From Date',
                                hintText: 'Select from date',
                                isRequired: true,
                                readOnly: true,
                                showLeadingIcon: true,
                                leadingIcon: Icons.calendar_today_outlined,
                                fillColor: _selectedLeaveType == null
                                    ? colorScheme.onSurface.withValues(
                                        alpha: 0.06,
                                      )
                                    : null,
                                suffix: _fromDate != null
                                    ? IconButton(
                                        icon: const Icon(
                                          Icons.clear_rounded,
                                          size: 18,
                                        ),
                                        onPressed: () {
                                          setState(() {
                                            _fromDate = null;
                                            _fromDateController.clear();
                                            _autoCalculateDays();
                                          });
                                        },
                                      )
                                    : null,
                                onTap: () {
                                  if (_selectedLeaveType == null) {
                                    ToastService.show(
                                      'Please select a leave type first',
                                      type: ToastType.error,
                                    );
                                    return;
                                  }
                                  _pickDate(isFrom: true);
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: CustomTextField(
                                controller: _uptoDateController,
                                title: 'Upto Date',
                                hintText: 'Select upto date',
                                isRequired: true,
                                readOnly: true,
                                showLeadingIcon: true,
                                leadingIcon: Icons.calendar_today_outlined,
                                fillColor: _fromDate == null
                                    ? colorScheme.onSurface.withValues(
                                        alpha: 0.06,
                                      )
                                    : null,
                                suffix: _uptoDate != null
                                    ? IconButton(
                                        icon: const Icon(
                                          Icons.clear_rounded,
                                          size: 18,
                                        ),
                                        onPressed: () {
                                          setState(() {
                                            _uptoDate = null;
                                            _uptoDateController.clear();
                                            _autoCalculateDays();
                                          });
                                        },
                                      )
                                    : null,
                                onTap: _fromDate != null
                                    ? () => _pickDate(isFrom: false)
                                    : () => ToastService.show(
                                        'Please select a from date first',
                                        type: ToastType.error,
                                      ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        CustomTextField(
                          controller: _numberOfDaysController,
                          title: 'Number of Days',
                          hintText: 'Auto-calculated',
                          isOnlyNumber: true,
                          readOnly: true,
                        ),
                        const SizedBox(height: 16),

                        CustomTextField(
                          controller: _detailsController,
                          title: 'Reason / Details',
                          hintText: 'Enter reason for leave',
                          maxLines: 3,
                          capitalization: TextCapitalization.sentences,
                          onChanged: (_) => setState(() {}),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Footer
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
                    onPressed:
                        (_isSaving || (widget.edit && !_checkHasChanges()))
                        ? null
                        : _handleSave,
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
                        : Text(
                            widget.edit
                                ? 'Update Leave'
                                : _isAdminMode
                                ? 'Add Leave'
                                : 'Apply Leave',
                            style: const TextStyle(fontWeight: FontWeight.bold),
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
