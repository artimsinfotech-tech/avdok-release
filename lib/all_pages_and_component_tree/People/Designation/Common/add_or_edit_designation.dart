import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/multiselect_dropdown.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Components/permissions/permissions_list.dart';
import '../../../../Global/Constants/permission_keys.dart';
import '../../../../services/designation_service.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../../../Global/toast/toast_service.dart';
import 'package:avdok/services/hierarchy.dart';

class AddOrEditDesignation extends StatefulWidget {
  final VoidCallback? onCreated;
  final bool edit;
  final DesignationData? designation;
  final List<DesignationData>? initialDesignations;

  const AddOrEditDesignation({
    super.key,
    this.onCreated,
    this.edit = false,
    this.designation,
    this.initialDesignations,
  });

  @override
  State<AddOrEditDesignation> createState() => _AddOrEditDesignationState();
}

class _AddOrEditDesignationState extends State<AddOrEditDesignation> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();

  /// Designations this one reports to (one or more).
  List<String> _selectedParents = [];

  /// Designations that report to this one. Ticking one moves it under this
  /// designation (see computeChildChanges); in edit mode it starts with the
  /// designations already reporting here.
  Set<String> _selectedChildren = {};
  Set<String> _initialChildren = {};
  List<DesignationData> _designations = [];
  bool _isLoading = true;
  bool _isSaving = false;

  final Map<String, List<String>> _permissionsState = {};
  final Map<String, List<String>> _initialPermissionsState = {};

  Map<String, List<String>> _buildDefaultPermissions() {
    // Define tab groups
    final districtCourtComplex = ['district', 'court_complex'];
    final taskClientServiceLeaveType = ['clients', 'services', 'leave_type'];
    final myHrViewOnlyTabs = [
      'my_hr_attendance',
      'my_hr_holiday_list',
      'my_hr_payslip',
    ];

    return {
      PermissionKeys.managesApproval: <String>[],

      PermissionKeys.canView: [
        // Master > district, court complex
        ...districtCourtComplex,
        // Cases
        'cases',
        // Tasks
        'tasks',
        // Calendar
        'calender_hearing_date',
        'calender_appointments',
        // My HR > attendance, holiday list, payslip (view only)
        ...myHrViewOnlyTabs,
        // My HR > leave (all permissions)
        'my_hr_leave',
      ],

      PermissionKeys.canViewAll: [
        'cases', // View All Cases: true
      ],

      PermissionKeys.canCreate: [
        // Master > district, court complex
        ...districtCourtComplex,
        // Master > task type, clients, service, leave type
        ...taskClientServiceLeaveType,
        // Cases
        'cases',
        // Calendar
        'calender_hearing_date',
        'calender_appointments',
        // My HR > leave
        'my_hr_leave',
      ],

      PermissionKeys.createNeedsApproval: [
        // Master > district, court complex
        ...districtCourtComplex,
        // Master > task type, clients, service, leave type
        ...taskClientServiceLeaveType,
        // Cases
        'cases',
        // Calendar
        'calender_hearing_date',
        'calender_appointments',
      ],

      PermissionKeys.canUpdate: [
        // Master > district, court complex
        ...districtCourtComplex,
        // Master > task type, clients, service, leave type
        ...taskClientServiceLeaveType,
        // Cases
        'cases',
        // Calendar
        'calender_hearing_date',
        'calender_appointments',
        // My HR > leave
        'my_hr_leave',
      ],

      PermissionKeys.updateNeedsApproval: [
        // Master > district, court complex
        ...districtCourtComplex,
        // Master > task type, clients, service, leave type
        ...taskClientServiceLeaveType,
        // Cases
        'cases',
        // Calendar
        'calender_hearing_date',
        'calender_appointments',
      ],

      PermissionKeys.canDelete: [
        // My HR > leave
        'my_hr_leave',
      ],

      PermissionKeys.deleteNeedsApproval: <String>[],
    };
  }

  Map<String, List<String>> _copyPermissions(
    Map<String, List<String>> permissions,
  ) {
    return {
      for (final key in PermissionKeys.all)
        key: List<String>.from(permissions[key] ?? const <String>[]),
    };
  }

  bool _permissionsAreEqual(
    Map<String, List<String>> first,
    Map<String, List<String>> second,
  ) {
    for (final key in PermissionKeys.all) {
      final firstValues = first[key]?.toSet() ?? const <String>{};
      final secondValues = second[key]?.toSet() ?? const <String>{};
      if (firstValues.length != secondValues.length ||
          !firstValues.containsAll(secondValues)) {
        return false;
      }
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    if (widget.edit && widget.designation != null) {
      _nameController.text = widget.designation!.designationName ?? '';
      _selectedParents = List.of(widget.designation!.parentIds);
    }
    if (widget.initialDesignations != null) {
      _setDesignations(widget.initialDesignations!);
      _isLoading = false;
    }
    final defaultPermissions = _buildDefaultPermissions();
    _permissionsState.addAll(_copyPermissions(defaultPermissions));
    _initialPermissionsState.addAll(_copyPermissions(defaultPermissions));
    _loadDesignations();
  }

  Future<void> _loadDesignations() async {
    try {
      // Start loading
      setState(() {
        _isLoading = true;
      });

      // Fetch fresh from Supabase
      final fresh = await DesignationService.getDesignations();
      if (mounted) {
        setState(() {
          _setDesignations(fresh);
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String? get _selfId => widget.edit ? widget.designation?.id : null;

  void _setDesignations(List<DesignationData> list) {
    _designations = list.where((d) => !d.rowDeleted).toList();
    final known = {for (final d in _designations) d.id};
    // Drop parents that no longer exist (removed designations).
    _selectedParents = _selectedParents.where(known.contains).toList();
    final self = _selfId;
    if (self != null) {
      final children = {
        for (final d in _designations)
          if (d.parentIds.contains(self)) d.id,
      };
      // Keep what the user already ticked/unticked if the list refreshes.
      if (_initialChildren.isEmpty && _selectedChildren.isEmpty) {
        _selectedChildren = {...children};
      }
      _initialChildren = children;
    }
  }

  ParentGraph get _graph => ParentGraph.ofDesignations(_designations);

  String _nameOf(String id) =>
      _designations.where((d) => d.id == id).firstOrNull?.designationName ??
      'Unknown';

  /// Designations this one may report to: not itself, nothing below it, and
  /// nothing below a designation ticked as reporting to it (that would make
  /// a loop).
  List<DesignationData> get _parentOptions {
    final graph = _graph;
    final self = _selfId;
    final blocked = <String>{
      ?self,
      if (self != null) ...graph.descendantsOf(self),
      for (final c in _selectedChildren) ...{c, ...graph.descendantsOf(c)},
    };
    return _designations.where((d) => !blocked.contains(d.id)).toList();
  }

  /// Designations that may report to this one: the firm's own designations
  /// (global ones like Admin cannot be moved), not itself and nothing above
  /// it.
  List<DesignationData> get _childOptions {
    final graph = _graph;
    final self = _selfId;
    final firmId = Globals.firmDetails?.id;
    final above = graph.ancestorsOfAll(_selectedParents);
    return _designations
        .where(
          (d) =>
              d.id != self &&
              d.firmId == firmId &&
              !d.showToAll &&
              !above.contains(d.id),
        )
        .toList();
  }

  bool _checkHasChanges() {
    // Initial comparison values
    final initialName = widget.edit
        ? (widget.designation?.designationName ?? '')
        : '';
    final initialParents = widget.edit
        ? widget.designation!.parentIds.toSet()
        : <String>{};

    // Check if name changed
    if (_nameController.text.trim() != initialName) return true;

    // Check if reports to / reporting here changed
    if (!_sameSet(_selectedParents.toSet(), initialParents)) return true;
    if (!_sameSet(_selectedChildren, _initialChildren)) return true;

    if (!widget.edit &&
        !_permissionsAreEqual(_permissionsState, _initialPermissionsState)) {
      return true;
    }

    return false;
  }

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  /// Updates to the designations ticked/unticked as reporting here.
  List<SyncOp> _childOps(String selfId, String selfName) {
    final changes = computeChildChanges(
      nodeId: selfId,
      newParents: _selectedParents,
      oldChildren: _initialChildren,
      newChildren: _selectedChildren,
      graph: _graph,
    );
    return [
      for (final c in changes)
        SyncOp(
          tableName: 'designation',
          data: {'id': c.id, 'reports_to': c.parents},
          type: SyncType.update,
          description:
              'Reporting line of ${_nameOf(c.id)} changed with $selfName',
        ),
    ];
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;
    // Validate the fields (this will trigger the red borders)
    final isValid = _formKey.currentState?.validate() ?? false;

    final name = _nameController.text.trim();
    if (name.isEmpty) {
      ToastService.show('Please enter designation name', type: ToastType.error);
      if (!isValid) return;
    }

    if (_selectedParents.isEmpty) {
      ToastService.show('Please select reports to', type: ToastType.error);
      if (!isValid) return;
    }

    if (!isValid) return;

    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      ToastService.show('Firm details not found', type: ToastType.error);
      return;
    }

    setState(() => _isSaving = true);

    try {
      final List<SyncOp> ops = [];

      if (widget.edit && widget.designation != null) {
        // 1. UPDATE Designation
        final data = {
          'id': widget.designation!.id,
          'designation_name': name,
          'reports_to': _selectedParents,
          'firm_id': firmId,
        };
        ops.addAll(_childOps(widget.designation!.id, name));
        ops.add(
          SyncOp(
            tableName: 'designation',
            data: data,
            type: SyncType.update,
            description: 'Updated designation: $name',
          ),
        );

        // Note: permissions are usually edited separately for existing designations
      } else {
        // 1. INSERT Designation
        final dsgId = const Uuid().v4();
        final designationData = {
          'id': dsgId,
          'designation_name': name,
          'reports_to': _selectedParents,
          'firm_id': firmId,
          'show_to_all': false,
        };
        ops.add(
          SyncOp(
            tableName: 'designation',
            data: designationData,
            type: SyncType.insert,
            description: 'Created new designation: $name',
          ),
        );

        // 2. INSERT Permissions
        final permId = const Uuid().v4();
        List<String> permissionValues(String key) =>
            List<String>.from(_permissionsState[key] ?? const <String>[]);

        final permissionsData = {
          'id': permId,
          'firm_id': firmId,
          'dsg_id': dsgId,
          'emp_id': null,
          PermissionKeys.managesApproval: permissionValues(
            PermissionKeys.managesApproval,
          ),
          PermissionKeys.canView: permissionValues(PermissionKeys.canView),
          PermissionKeys.canViewAll: permissionValues(
            PermissionKeys.canViewAll,
          ),
          PermissionKeys.canCreate: permissionValues(PermissionKeys.canCreate),
          PermissionKeys.createNeedsApproval: permissionValues(
            PermissionKeys.createNeedsApproval,
          ),
          PermissionKeys.canUpdate: permissionValues(PermissionKeys.canUpdate),
          PermissionKeys.updateNeedsApproval: permissionValues(
            PermissionKeys.updateNeedsApproval,
          ),
          PermissionKeys.canDelete: permissionValues(PermissionKeys.canDelete),
          PermissionKeys.deleteNeedsApproval: permissionValues(
            PermissionKeys.deleteNeedsApproval,
          ),
          'row_deleted': false,
        };
        ops.add(
          SyncOp(
            tableName: 'permissions',
            data: permissionsData,
            type: SyncType.insert,
            description: 'Initialized permissions for new designation: $name',
          ),
        );

        // 3. Move the designations ticked as reporting to the new one.
        ops.addAll(_childOps(dsgId, name));
      }

      if (!context.mounted) return;
      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          ToastService.show(
            widget.edit
                ? 'Designation updated successfully'
                : 'Designation created successfully',
            type: ToastType.success,
          );
          final route = ModalRoute.of(context);
          widget.onCreated?.call();
          if (context.mounted && route is PopupRoute && route.isCurrent) {
            Navigator.pop(context);
          }
        },
      );
    } catch (e) {
      if (!context.mounted) return;
      ToastService.show(
        'Failed to save designation: $e',
        type: ToastType.error,
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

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
              'Are you sure you want to discard this designation? All entered data will be lost.',
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        child: Container(
          width: !AppBreakpoints.isCompact(context) ? 500 : double.infinity,
          constraints: BoxConstraints(
            maxWidth: !AppBreakpoints.isCompact(context)
                ? 500
                : double.infinity,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: !AppBreakpoints.isCompact(context)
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
                            widget.edit
                                ? Icons.manage_accounts_outlined
                                : Icons.person_add_alt_1_outlined,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          widget.edit ? 'Edit Designation' : 'New Designation',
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
                              'Are you sure you want to discard this designation? All entered data will be lost.',
                          confirmText: 'Discard',
                          isDestructive: true,
                          icon: Icons.delete_outline_rounded,
                          onConfirm: () => Navigator.pop(context),
                        );
                      },
                      icon: const Icon(Icons.close_rounded),
                      style: IconButton.styleFrom(
                        hoverColor: colorScheme.error.withValues(alpha: 0.1),
                      ),
                    ),
                  ],
                ),
              ),

              // Body
              Expanded(
                child: Form(
                  key: _formKey,
                  child: ListView(
                    padding: const EdgeInsets.all(24),
                    children: [
                      // Name Field
                      CustomTextField(
                        controller: _nameController,
                        title: 'Designation Name',
                        hintText: 'e.g. Senior Associate',
                        fillColor: colorScheme.outline.withValues(alpha: 0.4),
                        capitalization: TextCapitalization.words,
                        isRequired: true,
                      ),
                      const SizedBox(height: 20),

                      // Reports To (one or more)
                      MultiSelectDropdown<String>(
                        title: 'Reports To',
                        selectedValues: _selectedParents,
                        isRequired: true,
                        showSearch: true,
                        searchHintText: 'Search designations...',
                        hintText: _isLoading
                            ? 'Loading...'
                            : 'Select one or more designations',
                        fillColor: colorScheme.outline.withValues(alpha: 0.4),
                        displayStringForOption: _nameOf,
                        items: [
                          for (final d in _parentOptions)
                            DropdownMenuItem<String>(
                              value: d.id,
                              child: Text(d.designationName ?? ''),
                            ),
                        ],
                        onChanged: (values) {
                          setState(() {
                            _selectedParents = values;
                            // A designation that is now above this one can
                            // no longer report to it.
                            final above = _graph.ancestorsOfAll(values);
                            _selectedChildren.removeAll(above);
                          });
                        },
                      ),
                      const SizedBox(height: 20),

                      // Who reports to this designation
                      MultiSelectDropdown<String>(
                        title: 'Who Reports To This Designation',
                        selectedValues: _selectedChildren.toList(),
                        validate: false,
                        showSearch: true,
                        searchHintText: 'Search designations...',
                        hintText: _isLoading
                            ? 'Loading...'
                            : 'Optional: select designations',
                        fillColor: colorScheme.outline.withValues(alpha: 0.4),
                        displayStringForOption: _nameOf,
                        items: [
                          for (final d in _childOptions)
                            DropdownMenuItem<String>(
                              value: d.id,
                              child: Text(
                                labelWithParents(
                                  d.designationName ?? '',
                                  d.parentIds.map(
                                    (p) => _designations
                                        .where((x) => x.id == p)
                                        .firstOrNull
                                        ?.designationName,
                                  ),
                                ),
                              ),
                            ),
                        ],
                        onChanged: (values) {
                          setState(() => _selectedChildren = values.toSet());
                        },
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Selected designations move under this one. If they '
                        'reported to a designation above it, that link is '
                        'replaced (e.g. adding a Manager under Admin moves '
                        'the selected roles from Admin to Manager).',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 24),

                      if (!widget.edit) ...[
                        // Permissions
                        Row(
                          children: [
                            Icon(
                              Icons.security_rounded,
                              size: 18,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Permissions',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (!widget.edit) ...[
                        const SizedBox(height: 12),
                        // Caution Banner
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: colorScheme.error.withValues(alpha: 0.05),
                            border: Border.all(
                              color: colorScheme.error.withValues(alpha: 0.5),
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: RichText(
                            text: TextSpan(
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.error,
                                height: 1.4,
                              ),
                              children: [
                                TextSpan(
                                  text: 'Note',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    decoration: TextDecoration.underline,
                                    decorationColor: Colors.red,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                                const TextSpan(
                                  text:
                                      ' : Configure the initial access for this designation. These settings can be changed later from the Permissions tab.',
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: colorScheme.outline.withValues(alpha: 0.4),
                            border: Border.all(
                              color: colorScheme.outline.withValues(alpha: 0.8),
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: PermissionsList.draft(
                            permissions: _permissionsState,
                            onChanged: (permissions) {
                              setState(() {
                                _permissionsState
                                  ..clear()
                                  ..addAll(_copyPermissions(permissions));
                              });
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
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
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            widget.edit ? 'Save Changes' : 'Create Designation',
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
