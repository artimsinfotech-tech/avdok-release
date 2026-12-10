import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:rxdart/rxdart.dart';
import 'package:uuid/uuid.dart';
import '../../../../database/database.dart'
    show AppDatabase, AppUser, DesignationData, LeavePackage, LeaveType;
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Components/section_card.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/file_viewer.dart' show storageImageProvider;
import '../../../../Global/widgets/multiselect_dropdown.dart';
import '../../../../services/designation_service.dart';
import '../../../../services/globals.dart';
import '../../../../services/user_service.dart';
import '../../../Master/Leave_type/Common/add_or_edit_leave_type.dart';

class LeaveConfigData {
  final String? id; // leave_package.id
  final String? leaveTypeId;
  final String? fyYear;
  final String numberOfDays;
  final bool assignedToAll;
  final List<String> customAssignedTo;
  final bool monthlyCap;
  final String maxMonthlyCap;
  final bool deductMoney;
  // 'per_day_salary' | 'custom'
  final String amountDeductionType;
  final String customDeductionAmount;
  // 'none' | 'carry_forward'
  final String unusedLeaveType;
  final int carryForwardYears;
  final bool allowPastDate;

  const LeaveConfigData({
    this.id,
    this.leaveTypeId,
    this.fyYear,
    required this.numberOfDays,
    required this.assignedToAll,
    required this.customAssignedTo,
    required this.monthlyCap,
    required this.maxMonthlyCap,
    required this.deductMoney,
    required this.amountDeductionType,
    required this.customDeductionAmount,
    required this.unusedLeaveType,
    this.carryForwardYears = 1,
    this.allowPastDate = false,
  });

  factory LeaveConfigData.fromLeavePackage(LeavePackage p) {
    List<String> assignedIds = [];
    try {
      final raw = p.customAssignedTo;
      if (raw.isNotEmpty) {
        assignedIds = List<String>.from(jsonDecode(raw) as List);
      }
    } catch (_) {}

    return LeaveConfigData(
      id: p.id,
      leaveTypeId: p.leaveTypeId,
      fyYear: p.fyYear,
      numberOfDays:
          p.numberOfDays != null ? p.numberOfDays!.toStringAsFixed(0) : '',
      assignedToAll: p.assignedToAll,
      customAssignedTo: assignedIds,
      monthlyCap: p.monthlyCap,
      maxMonthlyCap: p.maxMonthlyCap ?? '',
      deductMoney: p.deductMoney,
      amountDeductionType: p.amountDeductionType ?? 'per_day_salary',
      customDeductionAmount: p.customDeductionAmount != null
          ? p.customDeductionAmount!.toStringAsFixed(0)
          : '',
      unusedLeaveType: p.unusedLeaveType ?? 'none',
      carryForwardYears: p.carryForwardYears ?? 1,
      allowPastDate: p.allowPastDate,
    );
  }
}

class AddNewLeaveDialog extends StatefulWidget {
  final LeaveConfigData? initialData;
  final String? fyYear;

  /// When true the form renders full-width with a drag handle and rounded
  /// top corners, suitable for [showModalBottomSheet] on phone layouts.
  final bool asBottomSheet;

  const AddNewLeaveDialog({
    super.key,
    this.initialData,
    this.fyYear,
    this.asBottomSheet = false,
  });

  @override
  State<AddNewLeaveDialog> createState() => _AddNewLeaveDialogState();
}

class _AddNewLeaveDialogState extends State<AddNewLeaveDialog> {
  final _numberCtrl = TextEditingController();
  final _customDeductionCtrl = TextEditingController();
  final _maxMonthlyCapCtrl = TextEditingController();

  String? _selectedLeaveTypeId;
  late String _fyYear;

  List<String> _customAssignedTo = [];
  bool _assignedToAll = true;
  bool _submitted = false;
  bool _isSaving = false;

  bool _monthlyCap = false;

  bool _deductMoney = false;
  String _amountDeductionType = 'per_day_salary';
  String _unusedLeaveType = 'none';
  int _carryForwardYears = 1;
  bool _allowPastDate = false;

  List<LeaveType> _leaveTypes = [];
  StreamSubscription? _leaveTypeSub;
  List<LeavePackage> _existingPackages = [];
  StreamSubscription? _packageSub;

  bool get _isEdit => widget.initialData != null;
  bool _canCreateLeaveType = false;

  String get _currentFY {
    final now = DateTime.now();
    final startYear = FinancialYear.current.startYearOf(now);
    return FinancialYear.current.label(startYear);
  }

  @override
  void initState() {
    super.initState();
    _fyYear = widget.initialData?.fyYear ?? widget.fyYear ?? _currentFY;

    final d = widget.initialData;
    if (d != null) {
      _selectedLeaveTypeId = d.leaveTypeId;
      _numberCtrl.text = d.numberOfDays;
      _assignedToAll = d.assignedToAll;
      _customAssignedTo = List.from(d.customAssignedTo);
      _monthlyCap = d.monthlyCap;
      _maxMonthlyCapCtrl.text = d.maxMonthlyCap;
      _deductMoney = d.deductMoney;
      _amountDeductionType = d.amountDeductionType;
      _customDeductionCtrl.text = d.customDeductionAmount;
      _unusedLeaveType = d.unusedLeaveType;
      _carryForwardYears = d.carryForwardYears;
      _allowPastDate = d.allowPastDate;
    }

    _numberCtrl.addListener(_onFieldChanged);
    _maxMonthlyCapCtrl.addListener(_onFieldChanged);
    _initLeaveTypeStream();
    _checkLeaveTypePermission();
  }

  Future<void> _checkLeaveTypePermission() async {
    final user = Globals.userDetails;
    final isAdmin = user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;
    if (isAdmin) {
      if (mounted) setState(() => _canCreateLeaveType = true);
      return;
    }
    final permission = await userPermission('leave_type');
    if (mounted) setState(() => _canCreateLeaveType = permission.hasCanCreate);
  }

  void _showAddLeaveTypeDrawer() {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Add Leave Type',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) => Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: Colors.transparent,
          child: SizedBox(
            width: 500,
            height: double.infinity,
            child: AddOrEditLeaveType(
              onCreated: () => Navigator.of(context).pop(),
            ),
          ),
        ),
      ),
      transitionBuilder: (context, animation, secondaryAnimation, child) =>
          SlideTransition(
        position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
            .animate(CurvedAnimation(
                parent: animation, curve: Curves.easeInOutCubic)),
        child: child,
      ),
    );
  }

  void _initLeaveTypeStream() {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;
    final db = AppDatabase.instance;
    _leaveTypeSub = (db.select(db.leaveTypes)
          ..where((t) => t.firmId.equals(firmId))
          ..where((t) => t.rowDeleted.equals(false))
          ..orderBy([(t) => OrderingTerm.asc(t.leaveName)]))
        .watch()
        .listen((rows) {
      if (mounted) setState(() => _leaveTypes = rows);
    });
    _packageSub = (db.select(db.leavePackages)
          ..where(
            (t) =>
                t.firmId.equals(firmId) &
                t.fyYear.equals(_fyYear) &
                t.rowDeleted.equals(false),
          ))
        .watch()
        .listen((rows) {
      if (mounted) setState(() => _existingPackages = rows);
    });
  }

  void _onFieldChanged() => setState(() {});

  bool _checkHasChanges() {
    final d = widget.initialData;
    if (d != null) {
      if (_selectedLeaveTypeId != d.leaveTypeId) return true;
      if (_numberCtrl.text.trim() != d.numberOfDays) return true;
      if (_assignedToAll != d.assignedToAll) return true;
      if (!_assignedToAll) {
        if (_customAssignedTo.length != d.customAssignedTo.length ||
            !_customAssignedTo.every((id) => d.customAssignedTo.contains(id))) {
          return true;
        }
      }
      if (_monthlyCap != d.monthlyCap) return true;
      if (_monthlyCap &&
          _maxMonthlyCapCtrl.text.trim() != d.maxMonthlyCap) {
        return true;
      }
      if (_deductMoney != d.deductMoney) return true;
      if (_amountDeductionType != d.amountDeductionType) return true;
      if (_customDeductionCtrl.text.trim() != d.customDeductionAmount) {
        return true;
      }
      if (_unusedLeaveType != d.unusedLeaveType) return true;
      if (_carryForwardYears != d.carryForwardYears) return true;
      if (_allowPastDate != d.allowPastDate) return true;
      return false;
    }
    if (_selectedLeaveTypeId != null) return true;
    if (_numberCtrl.text.trim().isNotEmpty) return true;
    if (!_assignedToAll && _customAssignedTo.isNotEmpty) return true;
    if (_monthlyCap) return true;
    if (_deductMoney) return true;
    if (_unusedLeaveType != 'none') return true;
    return false;
  }

  void _confirmClose() {
    if (!_checkHasChanges()) {
      Navigator.of(context).pop();
      return;
    }
    ConfirmationDialog.show(
      context: context,
      title: 'Discard Changes?',
      message:
          'Are you sure you want to discard? All entered data will be lost.',
      confirmText: 'Discard',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () => Navigator.of(context).pop(),
    );
  }

  @override
  void dispose() {
    _leaveTypeSub?.cancel();
    _packageSub?.cancel();
    _numberCtrl.removeListener(_onFieldChanged);
    _maxMonthlyCapCtrl.removeListener(_onFieldChanged);
    _numberCtrl.dispose();
    _customDeductionCtrl.dispose();
    _maxMonthlyCapCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;
    setState(() => _submitted = true);
    if (_selectedLeaveTypeId == null) return;
    if (_numberCtrl.text.trim().isEmpty) return;
    if (!_assignedToAll && _customAssignedTo.isEmpty) return;
    if (_monthlyCap) {
      final capVal = int.tryParse(_maxMonthlyCapCtrl.text.trim());
      final totalDays = int.tryParse(_numberCtrl.text.trim()) ?? 0;
      if (capVal == null || capVal < 1 || capVal > totalDays) return;
    }

    setState(() => _isSaving = true);

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) throw Exception('Firm ID not found');

      // Auto-promote to All if every active employee is selected
      bool effectiveAssignedToAll = _assignedToAll;
      if (!_assignedToAll && _customAssignedTo.isNotEmpty) {
        final allUsers = await UserService.streamUsers().first;
        final activeIds =
            allUsers.where((u) => !u.terminated).map((u) => u.id).toSet();
        if (activeIds.isNotEmpty &&
            activeIds.every((id) => _customAssignedTo.contains(id))) {
          effectiveAssignedToAll = true;
        }
      }

      final permission = await userPermission('leave_package');
      final user = Globals.userDetails;
      final isAdmin = user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      if (!mounted) return;

      final id = widget.initialData?.id ?? const Uuid().v4();
      final syncType = _isEdit ? SyncType.update : SyncType.insert;

      final data = <String, dynamic>{
        'id': id,
        'firm_id': firmId,
        'leave_type_id': _selectedLeaveTypeId,
        'fy_year': _fyYear,
        'number_of_days':
            double.tryParse(_numberCtrl.text.trim()) ?? 0.0,
        'assigned_to_all': effectiveAssignedToAll,
        'custom_assigned_to':
            effectiveAssignedToAll ? [] : _customAssignedTo,
        'monthly_cap': _monthlyCap,
        'max_monthly_cap': _monthlyCap
            ? _maxMonthlyCapCtrl.text.trim()
            : null,
        'deduct_money': _deductMoney,
        'amount_deduction_type': _amountDeductionType,
        'custom_deduction_amount':
            double.tryParse(_customDeductionCtrl.text.trim()),
        'unused_leave_type': _unusedLeaveType,
        'carry_forward_years':
            _unusedLeaveType == 'carry_forward' ? _carryForwardYears : null,
        'allow_past_date': _allowPastDate,
      };

      final leaveName = _leaveTypes
              .where((t) => t.id == _selectedLeaveTypeId)
              .firstOrNull
              ?.leaveName ??
          _selectedLeaveTypeId;

      final bool canWrite =
          _isEdit ? permission.hasCanUpdate : permission.hasCanCreate;
      final bool needsApproval = _isEdit
          ? permission.hasUpdateNeedsApproval
          : permission.hasCreateNeedsApproval;

      if (isAdmin || (canWrite && !needsApproval)) {
        await LocalToCloud.syncData(
          context: context,
          ops: [
            SyncOp(
              tableName: 'leave_package',
              type: syncType,
              description: _isEdit
                  ? 'Updated leave config for "$leaveName" ($_fyYear)'
                  : 'Created leave config for "$leaveName" ($_fyYear)',
              data: data,
            ),
          ],
          onPop: () {
            ToastService.show(
              _isEdit ? 'Leave config updated' : 'Leave config added',
              type: ToastType.success,
            );
            Navigator.of(context).pop(true);
          },
        );
      } else if (canWrite && needsApproval) {
        final approvalId = const Uuid().v4();
        final recipientIds = await getApprovalRecipients('leave_package');
        final ops = <SyncOp>[
          SyncOp(
            tableName: 'global_approval',
            type: SyncType.insert,
            description:
                'Leave config ${_isEdit ? 'update' : 'create'} request for approval',
            data: {
              'id': approvalId,
              'description':
                  '${_isEdit ? 'Update' : 'Create'} Leave Config: $leaveName ($_fyYear)',
              'approval_type': _isEdit ? 'Update' : 'Insert',
              'status': 'Pending',
              'action_by': user!.id,
              'firm_id': firmId,
              'table_name': 'leave_package',
              if (_isEdit) 'update_or_delete_row_id': id,
              'new_data': jsonEncode(data),
            },
          ),
        ];
        if (recipientIds.isNotEmpty) {
          ops.add(SyncOp(
            tableName: 'notifications',
            type: SyncType.insert,
            data: {
              'id': const Uuid().v4(),
              'title':
                  'Leave Config ${_isEdit ? 'Update' : 'Create'} Request',
              'text':
                  'A request to ${_isEdit ? 'update' : 'create'} leave config for "$leaveName" was submitted by ${user.name ?? 'Employee'}.',
              'route_page': 'notifications',
              'send_to': jsonEncode(recipientIds),
            },
          ));
        }
        if (mounted) {
          await LocalToCloud.syncData(
            context: context,
            ops: ops,
            onPop: () {
              ToastService.show('Approval request sent',
                  type: ToastType.success);
              Navigator.of(context).pop(true);
            },
          );
        }
      } else {
        ToastService.show(
          'You do not have permission to ${_isEdit ? 'update' : 'create'} leave config',
          type: ToastType.error,
        );
      }
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to save: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final totalDays = int.tryParse(_numberCtrl.text.trim()) ?? 0;
    final asSheet = widget.asBottomSheet;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _confirmClose();
      },
      child: SafeArea(
        child: Container(
          width: asSheet ? double.infinity : 500,
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: asSheet
                ? const BorderRadius.only(
                    topLeft: Radius.circular(20),
                    topRight: Radius.circular(20),
                  )
                : const BorderRadius.only(
                    topLeft: Radius.circular(12),
                    bottomLeft: Radius.circular(12),
                  ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              if (asSheet)
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(top: 10, bottom: 2),
                    decoration: BoxDecoration(
                      color: cs.onSurfaceVariant.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              // ── Header ──────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 20, vertical: 16),
                decoration: BoxDecoration(
                  border: Border(
                      bottom: BorderSide(
                          color: cs.outline.withValues(alpha: 0.4))),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: cs.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.event_available_outlined,
                          color: cs.primary, size: 18),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isEdit
                                ? 'Edit Leave Package'
                                : 'Add Leave Package',
                            style: theme.textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            'FY $_fyYear',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: _confirmClose,
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Cancel',
                    ),
                  ],
                ),
              ),

              // ── Body ────────────────────────────────────────────────
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [

                      // ── Section 1: Basic Info ────────────────────────
                      SectionCard(
                        title: 'Basic Info',
                        icon: Icons.info_outline_rounded,
                        children: [
                          _fieldBlock(theme, cs,
                              label: 'Leave Type',
                              subtitle: 'Select which leave type to configure',
                              isRequired: true,
                              errorText: _submitted &&
                                      _selectedLeaveTypeId == null
                                  ? 'Please select a leave type'
                                  : null,
                              child: CustomDropdown<String>(
                                value: _selectedLeaveTypeId,
                                hintText: 'Select leave type',
                                fillColor:
                                    cs.outline.withValues(alpha: 0.6),
                                showAddButton: _canCreateLeaveType,
                                addButtonText: 'Add New Leave Type',
                                addButtonIcon: Icons.add_circle_outline_rounded,
                                requireConfirmation: false,
                                onAddPressed: _canCreateLeaveType
                                    ? _showAddLeaveTypeDrawer
                                    : null,
                                items: _leaveTypes
                                    .where((lt) {
                                      if (lt.id == _selectedLeaveTypeId) return true;
                                      return !_existingPackages.any(
                                          (p) => p.leaveTypeId == lt.id);
                                    })
                                    .map((lt) => DropdownMenuItem<String>(
                                          value: lt.id,
                                          child:
                                              Text(lt.leaveName ?? lt.id),
                                        ))
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(
                                        () => _selectedLeaveTypeId = v);
                                  }
                                },
                              )),
                          const SizedBox(height: 14),
                          _fieldBlock(theme, cs,
                              label: 'Number of Days',
                              subtitle:
                                  'Total leave allowance for this FY',
                              isRequired: true,
                              errorText: _submitted &&
                                      _numberCtrl.text.trim().isEmpty
                                  ? 'Number of days is required'
                                  : null,
                              child: CustomTextField(
                                controller: _numberCtrl,
                                hintText: 'e.g. 12',
                                isOnlyNumber: true,
                                showLeadingIcon: true,
                                leadingIcon:
                                    Icons.format_list_numbered_rounded,
                                validate: false,
                                fillColor:
                                    cs.outline.withValues(alpha: 0.6),
                              )),
                        ],
                      ),

                      const SizedBox(height: 16),
                      // ── Section 2: Eligibility ───────────────────────
                      SectionCard(
                        title: 'Eligibility',
                        icon: Icons.people_outline_rounded,
                        children: [
                          _fieldBlock(theme, cs,
                              label: 'Apply for Employee',
                              subtitle: 'Who can use this leave type',
                              isRequired: true,
                              errorText: _submitted &&
                                      !_assignedToAll &&
                                      _customAssignedTo.isEmpty
                                  ? 'Please select at least one employee'
                                  : null,
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.stretch,
                                children: [
                                  _toggleTabs(theme, cs),
                                  if (!_assignedToAll) ...[
                                    const SizedBox(height: 12),
                                    _employeeMultiSelect(theme, cs),
                                  ],
                                ],
                              )),
                          const SizedBox(height: 14),
                          _settingRow(theme, cs,
                              label: 'Allow past date submission',
                              subtitle:
                                  'Employees can apply leave for dates in the current FY before today',
                              value: _allowPastDate,
                              onChanged: (v) =>
                                  setState(() => _allowPastDate = v)),
                        ],
                      ),

                      const SizedBox(height: 16),
                      // ── Section 3: Monthly Cap ───────────────────────
                      SectionCard(
                        title: 'Monthly Cap',
                        icon: Icons.calendar_month_outlined,
                        children: [
                          _settingRow(theme, cs,
                              label: 'Enable monthly cap',
                              subtitle:
                                  'Limit how many days can be taken per month',
                              value: _monthlyCap,
                              onChanged: (v) =>
                                  setState(() => _monthlyCap = v)),
                          if (_monthlyCap) ...[
                            const SizedBox(height: 14),
                            _fieldBlock(theme, cs,
                                label: 'Max days per month',
                                subtitle:
                                    'Maximum leave days allowed in a single month (1 – $totalDays)',
                                isRequired: true,
                                errorText: () {
                                  if (!_submitted) return null;
                                  final v = int.tryParse(
                                      _maxMonthlyCapCtrl.text.trim());
                                  if (v == null) {
                                    return 'Please enter a valid number';
                                  }
                                  if (v < 1) return 'Minimum value is 1';
                                  if (totalDays > 0 && v > totalDays) {
                                    return 'Cannot exceed number of days ($totalDays)';
                                  }
                                  return null;
                                }(),
                                child: CustomTextField(
                                  controller: _maxMonthlyCapCtrl,
                                  hintText:
                                      '1 – ${totalDays > 0 ? totalDays : '…'}',
                                  isOnlyNumber: true,
                                  showLeadingIcon: true,
                                  leadingIcon: Icons.event_repeat_rounded,
                                  validate: false,
                                  fillColor:
                                      cs.outline.withValues(alpha: 0.6),
                                )),
                          ],
                        ],
                      ),

                      const SizedBox(height: 16),
                      // ── Section 4: Salary Deduction ──────────────────
                      SectionCard(
                        title: 'Salary Deduction',
                        icon: Icons.remove_circle_outline_rounded,
                        children: [
                          _settingRow(theme, cs,
                              label: 'Deduct money',
                              subtitle:
                                  'Reduce salary when this leave is used — the amount will be deducted every month',
                              value: _deductMoney,
                              onChanged: (v) =>
                                  setState(() => _deductMoney = v)),
                          if (_deductMoney) ...[
                            const SizedBox(height: 14),
                            _fieldBlock(theme, cs,
                                label: 'Amount to deduct',
                                subtitle:
                                    'How the deduction is calculated',
                                child: CustomDropdown<String>(
                                  value: _amountDeductionType,
                                  hintText: 'Select deduction type',
                                  fillColor:
                                      cs.outline.withValues(alpha: 0.6),
                                  items: const [
                                    DropdownMenuItem(
                                        value: 'per_day_salary',
                                        child: Text('Per day salary')),
                                    DropdownMenuItem(
                                        value: 'custom',
                                        child: Text('Custom amount')),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) {
                                      setState(() =>
                                          _amountDeductionType = v);
                                    }
                                  },
                                )),
                            if (_amountDeductionType == 'custom') ...[
                              const SizedBox(height: 12),
                              CustomTextField(
                                controller: _customDeductionCtrl,
                                hintText: 'Custom deduction amount',
                                isOnlyNumber: true,
                                showLeadingIcon: true,
                                leadingIcon:
                                    Icons.currency_rupee_rounded,
                                validate: false,
                                fillColor:
                                    cs.outline.withValues(alpha: 0.6),
                              ),
                            ],
                          ],
                        ],
                      ),

                      const SizedBox(height: 16),
                      // ── Section 5: Unused Leave Policy ───────────────
                      SectionCard(
                        title: 'Unused Leave Policy',
                        icon: Icons.event_repeat_rounded,
                        children: [
                          Text(
                            'What happens to remaining leaves at period-end',
                            style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant
                                    .withValues(alpha: 0.5)),
                          ),
                          const SizedBox(height: 10),
                          _tabRow(theme, cs,
                              options: const [
                                ('none', 'None', Icons.block_rounded),
                                (
                                  'carry_forward',
                                  'Carry Forward',
                                  Icons.forward_rounded
                                ),
                              ],
                              selected: _unusedLeaveType,
                              onSelect: (v) =>
                                  setState(() => _unusedLeaveType = v)),
                          if (_unusedLeaveType == 'carry_forward') ...[
                            const SizedBox(height: 12),
                            _fieldBlock(theme, cs,
                                label: 'Carry Forward Duration',
                                subtitle:
                                    'Unused leaves expire after this many years if unused',
                                child: CustomDropdown<int>(
                                  value: _carryForwardYears,
                                  hintText: 'Select duration',
                                  fillColor:
                                      cs.outline.withValues(alpha: 0.6),
                                  validate: false,
                                  isRequired: false,
                                  items: List.generate(
                                    5,
                                    (i) => DropdownMenuItem<int>(
                                      value: i + 1,
                                      child: Text(
                                          '${i + 1} ${i + 1 == 1 ? 'Year' : 'Years'}'),
                                    ),
                                  ),
                                  onChanged: (v) {
                                    if (v != null) {
                                      setState(() => _carryForwardYears = v);
                                    }
                                  },
                                )),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // ── Footer ──────────────────────────────────────────────
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 16, vertical: 16),
                decoration: BoxDecoration(
                  border: Border(
                      top: BorderSide(
                          color: cs.outline.withValues(alpha: 0.4))),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: (_isSaving ||
                            (_isEdit && !_checkHasChanges()))
                        ? null
                        : _handleSave,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      padding:
                          const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      elevation: 0,
                    ),
                    child: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white),
                          )
                        : Text(
                            _isEdit
                                ? 'Update Leave Config'
                                : 'Add Leave Config',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold),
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

  // ── UI helpers ───────────────────────────────────────────────────────

  Widget _toggleTabs(ThemeData theme, ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.outline.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          _applyTab(theme, cs,
              value: true,
              label: 'All',
              icon: Icons.people_rounded),
          _applyTab(theme, cs,
              value: false,
              label: 'Custom',
              icon: Icons.person_search_rounded),
        ],
      ),
    );
  }

  Widget _applyTab(ThemeData theme, ColorScheme cs,
      {required bool value,
      required String label,
      required IconData icon}) {
    final isSel = _assignedToAll == value;
    final isLight = cs.brightness == Brightness.light;
    return Expanded(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => setState(() => _assignedToAll = value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: isSel
                  ? (isLight ? Colors.black : Colors.white)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon,
                    size: 16,
                    color: isSel
                        ? (isLight ? Colors.white : Colors.black)
                        : cs.onSurfaceVariant),
                const SizedBox(width: 8),
                Text(label,
                    style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: isSel
                            ? (isLight ? Colors.white : Colors.black)
                            : cs.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabRow(
    ThemeData theme,
    ColorScheme cs, {
    required List<(String, String, IconData)> options,
    required String selected,
    required void Function(String) onSelect,
  }) {
    final isLight = cs.brightness == Brightness.light;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.outline.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: options.map((opt) {
          final isSel = selected == opt.$1;
          return Expanded(
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => onSelect(opt.$1),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 10),
                  decoration: BoxDecoration(
                    color: isSel
                        ? (isLight ? Colors.black : Colors.white)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(opt.$3,
                          size: 14,
                          color: isSel
                              ? (isLight ? Colors.white : Colors.black)
                              : cs.onSurfaceVariant),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(opt.$2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: isSel
                                    ? (isLight
                                        ? Colors.white
                                        : Colors.black)
                                    : cs.onSurfaceVariant)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _employeeMultiSelect(ThemeData theme, ColorScheme cs) {
    return StreamBuilder<(List<AppUser>, List<DesignationData>)>(
      stream: CombineLatestStream.combine2(
        UserService.streamUsers(),
        DesignationService.streamDesignations(),
        (a, b) => (a, b),
      ),
      builder: (context, snapshot) {
        final users = (snapshot.data?.$1 ?? <AppUser>[])
            .where((u) => !u.terminated)
            .toList()
          ..sort((a, b) =>
              (a.name ?? a.email ?? a.id)
                  .compareTo(b.name ?? b.email ?? b.id));
        final designations = snapshot.data?.$2 ?? [];
        return MultiSelectDropdown<String>(
          selectedValues: _customAssignedTo,
          hintText: 'Select employees',
          validate: false,
          fillColor: cs.outline.withValues(alpha: 0.6),
          showSearch: true,
          searchHintText: 'Search employees...',
          displayStringForOption: (userId) =>
              users
                  .where((e) => e.id == userId)
                  .firstOrNull
                  ?.name ??
              'Unknown',
          chipBuilder: (userId) {
            final u =
                users.where((e) => e.id == userId).firstOrNull;
            return Chip(
              avatar: CircleAvatar(
                radius: 12,
                backgroundColor: Colors.grey.shade300,
                backgroundImage: u != null &&
                        u.userImage != null &&
                        u.userImage!.isNotEmpty
                    ? storageImageProvider(u.userImage!)
                    : null,
                child: u == null ||
                        u.userImage == null ||
                        u.userImage!.isEmpty
                    ? Icon(Icons.person_rounded,
                        size: 14, color: Colors.grey.shade700)
                    : null,
              ),
              label: Text(u?.name ?? 'Unknown',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: cs.onPrimaryContainer)),
              deleteIcon:
                  Icon(Icons.close, size: 16, color: cs.onPrimaryContainer),
              onDeleted: () => setState(
                  () => _customAssignedTo.remove(userId)),
              backgroundColor: cs.primaryContainer,
              padding: EdgeInsets.zero,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            );
          },
          items: users.map((user) {
            final dsgName = designations
                .where((d) => d.id == user.designationId)
                .firstOrNull
                ?.designationName;
            return DropdownMenuItem<String>(
              value: user.id,
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 14,
                    backgroundColor:
                        cs.primary.withValues(alpha: 0.1),
                    backgroundImage: user.userImage != null &&
                            user.userImage!.isNotEmpty
                        ? storageImageProvider(user.userImage!)
                        : null,
                    child: user.userImage == null ||
                            user.userImage!.isEmpty
                        ? Icon(Icons.person,
                            size: 14, color: cs.primary)
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            user.name ?? user.email ?? 'Unknown',
                            style: theme.textTheme.bodyMedium
                                ?.copyWith(
                                    fontWeight: FontWeight.w500),
                            overflow: TextOverflow.ellipsis),
                        if (dsgName != null)
                          Container(
                            margin: const EdgeInsets.only(top: 2),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.purple
                                  .withValues(alpha: 0.1),
                              borderRadius:
                                  BorderRadius.circular(6),
                              border: Border.all(
                                  color: Colors.purple
                                      .withValues(alpha: 0.3)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.work_outline,
                                    size: 11,
                                    color: Colors.purple),
                                const SizedBox(width: 3),
                                Text(dsgName,
                                    style: theme.textTheme
                                        .labelSmall
                                        ?.copyWith(
                                            color: Colors.purple,
                                            fontWeight:
                                                FontWeight.w600,
                                            fontSize: 10)),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
          onChanged: (newSelection) =>
              setState(() => _customAssignedTo = newSelection),
        );
      },
    );
  }

  Widget _fieldBlock(
    ThemeData theme,
    ColorScheme cs, {
    required String label,
    required String subtitle,
    required Widget child,
    bool isRequired = false,
    String? errorText,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RichText(
          text: TextSpan(
            text: label,
            style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600, color: cs.onSurface),
            children: [
              if (isRequired)
                const TextSpan(
                    text: ' *',
                    style: TextStyle(color: Colors.red)),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Text(subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
                color:
                    cs.onSurfaceVariant.withValues(alpha: 0.5))),
        const SizedBox(height: 8),
        child,
        if (errorText != null) ...[
          const SizedBox(height: 4),
          Text(errorText,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: cs.error)),
        ],
      ],
    );
  }

  Widget _settingRow(ThemeData theme, ColorScheme cs,
      {required String label,
      required String subtitle,
      required bool value,
      required ValueChanged<bool> onChanged}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface)),
              const SizedBox(height: 2),
              Text(subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant
                          .withValues(alpha: 0.5))),
            ],
          ),
        ),
        const SizedBox(width: 12),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: SizedBox(
            height: 28,
            child: Switch.adaptive(
                value: value,
                activeTrackColor: cs.tertiary,
                onChanged: onChanged),
          ),
        ),
      ],
    );
  }
}

/// Phone entry point: opens [AddNewLeaveDialog] as a full-height modal bottom
/// sheet instead of the desktop right-hand drawer.
Future<bool?> showAddNewLeaveSheet(BuildContext context,
    {LeaveConfigData? initialData, String? fyYear}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (context) => FractionallySizedBox(
      heightFactor: 1,
      child: AddNewLeaveDialog(
        initialData: initialData,
        fyYear: fyYear,
        asBottomSheet: true,
      ),
    ),
  );
}

Future<bool?> showAddNewLeaveDialog(BuildContext context,
    {LeaveConfigData? initialData, String? fyYear}) {
  return showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Add Leave Config',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (context, anim1, anim2) => Align(
      alignment: Alignment.centerRight,
      child: AddNewLeaveDialog(initialData: initialData, fyYear: fyYear),
    ),
    transitionBuilder: (context, animation, secondary, child) {
      final curved =
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return SlideTransition(
        position: Tween<Offset>(
                begin: const Offset(1, 0), end: Offset.zero)
            .animate(curved),
        child: child,
      );
    },
  );
}
