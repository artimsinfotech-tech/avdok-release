import 'dart:io';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'dart:math';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/Components/image_crop/pick_and_crop_image.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/multiselect_dropdown.dart';
import '../../../../Global/Components/employee_option_row.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../services/designation_service.dart';
import '../../../../services/globals.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Constants/states.dart';
import '../../Designation/Common/add_or_edit_designation.dart';
import 'package:avdok/services/subscription_guard.dart';
import 'package:avdok/services/hierarchy.dart';

class AddEmployee extends StatefulWidget {
  final VoidCallback? onCreated;

  const AddEmployee({super.key, this.onCreated});

  @override
  State<AddEmployee> createState() => _AddEmployeeState();
}

class _AddEmployeeState extends State<AddEmployee> {
  final _formKey = GlobalKey<FormState>();

  Uint8List? _employeePhotoBytes;
  bool _isPickingImage = false;

  // Basic Details
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _dobController = TextEditingController();
  String? _selectedGender;

  // Employment Details
  final _joiningDateController = TextEditingController();
  String? _selectedDesignationId;

  /// Employees the new employee reports to (one or more).
  List<String> _managerIds = [];

  /// Existing employees that will report to the new one (optional). Saving
  /// moves them under the new employee (see computeChildChanges).
  Set<String> _reportIds = {};
  bool? _hasEnrolement;

  List<DesignationData> _allDesignations = [];
  List<AppUser> _assignableEmployees = [];
  List<AppUser> _reportCandidates = [];
  List<AppUser> _firmUsers = [];

  // Address
  final _landmarkController = TextEditingController();
  final _cityController = TextEditingController();
  final _pincodeController = TextEditingController();
  String? _selectedState;

  // Identity & Documents
  final _enrolementNumberController = TextEditingController();
  String? _enrolementFileName;
  String? _enrolementFilePath;
  Uint8List? _enrolementFileBytes;
  bool _isPickingEnrolement = false;
  final _adharNumberController = TextEditingController();
  String? _adharFileName;
  String? _adharFilePath;
  Uint8List? _adharFileBytes;
  bool _isPickingAdhar = false;

  // Emergency Contact
  final _emergencyPhoneController = TextEditingController();
  String? _selectedRelation;

  @override
  void initState() {
    super.initState();
    _loadDesignations();
  }

  Future<void> _loadDesignations() async {
    final designations = await DesignationService.getDesignations();
    if (mounted) {
      setState(() => _allDesignations = designations);
    }
  }

  void _showAddDesignation() {
    final isDesktop = !AppBreakpoints.isCompact(context);

    if (isDesktop) {
      showGeneralDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierLabel: 'Dismiss',
        barrierColor: Colors.black.withValues(alpha: 0.5),
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (dialogContext, animation, secondaryAnimation) {
          return Align(
            alignment: Alignment.centerRight,
            child: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: 500,
                height: double.infinity,
                child: AddOrEditDesignation(
                  initialDesignations: _allDesignations,
                  onCreated: () {
                    Navigator.of(dialogContext).pop();
                    if (mounted) _loadDesignations();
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
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (context) => Center(
        child: AddOrEditDesignation(
          initialDesignations: _allDesignations,
          onCreated: () {
            if (mounted) _loadDesignations();
          },
        ),
      ),
    );
  }

  bool _isSaving = false;

  String _generateEmployeeId() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final random = Random();
    final letterPart = String.fromCharCodes(
      Iterable.generate(
        5,
        (_) => chars.codeUnitAt(random.nextInt(chars.length)),
      ),
    );
    final numberPart = (100 + random.nextInt(900)).toString(); // 3 digits
    return '$letterPart$numberPart';
  }

  Future<void> _handleCreateEmployee() async {
    if (!Globals.checkInternetWithToast()) return;

    if (!await SubscriptionGuard.ensureCanAddEmployee()) return;

    final isValid = _formKey.currentState?.validate() ?? false;

    if (_selectedGender == null) {
      ToastService.show('Please select a gender', type: ToastType.error);
      if (!isValid) return;
    }
    if (_selectedDesignationId == null) {
      ToastService.show('Please select a designation', type: ToastType.error);
      if (!isValid) return;
    }
    if (_hasEnrolement == null) {
      ToastService.show(
        'Please select enrolment status',
        type: ToastType.error,
      );
      if (!isValid) return;
    }
    if (_selectedState == null) {
      ToastService.show('Please select a state', type: ToastType.error);
      if (!isValid) return;
    }
    if (_selectedRelation == null) {
      ToastService.show(
        'Please select emergency relation',
        type: ToastType.error,
      );
      if (!isValid) return;
    }

    if (!isValid) {
      ToastService.show(
        'Please fill all required fields correctly',
        type: ToastType.error,
      );
      return;
    }

    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      ToastService.show('Firm details not found', type: ToastType.error);
      return;
    }

    setState(() => _isSaving = true);

    try {
      final userId = const Uuid().v4();

      // Parse DOB CustomTextField (dd/mm/yyyy) to ISO string
      DateTime? parsedDob;
      if (_dobController.text.isNotEmpty) {
        try {
          final parts = _dobController.text.split('/');
          if (parts.length == 3) {
            parsedDob = DateTime(
              int.parse(parts[2]),
              int.parse(parts[1]),
              int.parse(parts[0]),
            );
          }
        } catch (_) {}
      }

      // Parse Joining Date
      DateTime? parsedJoiningDate;
      if (_joiningDateController.text.isNotEmpty) {
        try {
          final parts = _joiningDateController.text.split('/');
          if (parts.length == 3) {
            parsedJoiningDate = DateTime(
              int.parse(parts[2]),
              int.parse(parts[1]),
              int.parse(parts[0]),
            );
          }
        } catch (_) {}
      }

      final data = {
        'id': userId,
        'email': _emailController.text.isEmpty ? null : _emailController.text,
        'name': _nameController.text,
        'user': false,
        'admin': false,
        'designation_id': _selectedDesignationId,
        'dob': parsedDob?.toIso8601String(),
        'landmark': _landmarkController.text,
        'city': _cityController.text,
        'state': _selectedState,
        'pincode': _pincodeController.text,
        'enrolement_number': _hasEnrolement == true
            ? _enrolementNumberController.text
            : null,
        'adhar_number': _adharNumberController.text,
        'phone_number': _phoneController.text,
        'emargency_phone_number': _emergencyPhoneController.text,
        'employee_id': _generateEmployeeId(),
        'has_enrolement_no': _hasEnrolement,
        'firm_id': firmId,
        'assigned_to': _managerIds,
        'joining_date': parsedJoiningDate?.toIso8601String(),
        'firm_created': true,
        'user_details_created': true,
        'emargency_relation': _selectedRelation,
        'gender': _selectedGender,
        'user_image': null, // Will be set by file upload
        'enrolement_file_path': null, // Will be set by file upload
        'adhar_file_path': null, // Will be set by file upload
      };

      // Prepare file uploads
      final files = <FileUploadInfo>[];

      if (kIsWeb) {
        // Web: Pass bytes directly
        if (_employeePhotoBytes != null) {
          files.add(
            FileUploadInfo(
              fieldName: 'user_image',
              storagePath: 'userImage/$userId.jpg',
              file: _employeePhotoBytes,
              fileExtension: 'jpg',
            ),
          );
          data['user_image_size'] = _employeePhotoBytes!.lengthInBytes
              .toDouble();
        }
        if (_enrolementFileBytes != null) {
          files.add(
            FileUploadInfo(
              fieldName: 'enrolement_file_path',
              storagePath: 'enrolementFile/$userId.pdf',
              file: _enrolementFileBytes,
              fileExtension: 'pdf',
            ),
          );
          data['enrolement_file_path_size'] = _enrolementFileBytes!
              .lengthInBytes
              .toDouble();
        }
        if (_adharFileBytes != null) {
          files.add(
            FileUploadInfo(
              fieldName: 'adhar_file_path',
              storagePath: 'adharFile/$userId.pdf',
              file: _adharFileBytes,
              fileExtension: 'pdf',
            ),
          );
          data['adhar_file_path_size'] = _adharFileBytes!.lengthInBytes
              .toDouble();
        }
      } else {
        // Native: Pass File objects
        if (_employeePhotoBytes != null) {
          files.add(
            FileUploadInfo(
              fieldName: 'user_image',
              storagePath: 'userImage/$userId.jpg',
              file: _employeePhotoBytes,
              fileExtension: 'jpg',
            ),
          );
        }
        if (_enrolementFilePath != null) {
          files.add(
            FileUploadInfo(
              fieldName: 'enrolement_file_path',
              storagePath:
                  'enrolementFile/$userId${p.extension(_enrolementFilePath!)}',
              file: File(_enrolementFilePath!),
              fileExtension: p
                  .extension(_enrolementFilePath!)
                  .replaceFirst('.', ''),
            ),
          );
        }
        if (_adharFilePath != null) {
          files.add(
            FileUploadInfo(
              fieldName: 'adhar_file_path',
              storagePath: 'adharFile/$userId${p.extension(_adharFilePath!)}',
              file: File(_adharFilePath!),
              fileExtension: p.extension(_adharFilePath!).replaceFirst('.', ''),
            ),
          );
        }
      }

      if (!mounted) return;

      // Move the employees ticked as reporting to the new one.
      final reportChanges = computeChildChanges(
        nodeId: userId,
        newParents: _managerIds,
        oldChildren: const {},
        newChildren: _reportIds,
        graph: ParentGraph.ofUsers(_firmUsers),
      );

      await LocalToCloud.syncData(
        context: context,
        ops: [
          SyncOp(
            tableName: 'users',
            data: data,
            type: SyncType.insert,
            description: 'Created new employee: ${_nameController.text}',
            files: files.isNotEmpty ? files : null,
          ),
          for (final c in reportChanges)
            SyncOp(
              tableName: 'users',
              data: {'id': c.id, 'assigned_to': c.parents},
              type: SyncType.update,
              description:
                  '${_userName(c.id)} now reports to ${_nameController.text}',
            ),
        ],
        onPop: () {
          ToastService.show(
            'Employee created successfully',
            type: ToastType.success,
          );
          widget.onCreated?.call();
        },
      );
    } catch (e) {
      if (mounted) {
        ToastService.show(
          'Failed to create employee: $e',
          type: ToastType.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  DesignationData? _selectedDesignation() {
    final id = _selectedDesignationId;
    if (id == null) return null;
    return _allDesignations.where((d) => d.id == id).firstOrNull;
  }

  bool _isAdminDesignationSelected() {
    final name = _selectedDesignation()?.designationName?.trim().toLowerCase();
    return name == 'admin';
  }

  /// Returns designations that are "higher" than [dsgId]: every designation
  /// reached by walking up its reports-to parents (all of them, any level).
  Set<String> _getHigherDesignationIds(String dsgId) =>
      ParentGraph.ofDesignations(_allDesignations).ancestorsOf(dsgId);

  String _userName(String id) {
    final u = _firmUsers.where((e) => e.id == id).firstOrNull;
    return u?.name ?? u?.email ?? 'Unknown';
  }

  /// Picker row: photo, name and designation tag.
  Widget _employeeOption(AppUser u, {String? subtitle}) => EmployeeOptionRow(
    name: u.name ?? u.email ?? 'Unknown',
    imageUrl: u.userImage,
    designation: _allDesignations
        .where((d) => d.id == u.designationId)
        .firstOrNull
        ?.designationName,
    subtitle: subtitle,
  );

  Widget _employeeChipAvatar(String id) => EmployeeAvatar(
    name: _userName(id),
    imageUrl: _firmUsers.where((e) => e.id == id).firstOrNull?.userImage,
  );

  Future<void> _loadAssignableEmployees(String selectedDsgId) async {
    final higherIds = _getHigherDesignationIds(selectedDsgId);
    final lowerIds = ParentGraph.ofDesignations(
      _allDesignations,
    ).descendantsOf(selectedDsgId);
    final db = AppDatabase.instance;
    final allEmployees = await (db.select(
      db.appUsers,
    )..where((t) => t.rowDeleted.equals(false))).get();
    // Who can report to the new employee: active employees of a designation
    // below the selected one.
    final reportCandidates =
        allEmployees
            .where(
              (e) =>
                  !e.terminated &&
                  e.admin != true &&
                  e.adminAdvocate != true &&
                  e.designationId != null &&
                  lowerIds.contains(e.designationId),
            )
            .toList()
          ..sort(
            (a, b) => (a.name ?? '').toLowerCase().compareTo(
              (b.name ?? '').toLowerCase(),
            ),
          );
    final employees = allEmployees
        .where(
          (e) =>
              !e.terminated &&
              ((e.designationId != null &&
                      higherIds.contains(e.designationId)) ||
                  e.admin == true ||
                  e.adminAdvocate == true),
        )
        .toList();
    if (mounted) {
      setState(() {
        _firmUsers = allEmployees;
        _assignableEmployees = employees;
        _reportCandidates = reportCandidates;
        final allowed = {for (final e in employees) e.id};
        _managerIds = _managerIds.where(allowed.contains).toList();
        final allowedReports = {for (final e in reportCandidates) e.id};
        _reportIds = _reportIds.where(allowedReports.contains).toSet();
      });
    }
  }

  bool _checkHasChanges() {
    return _nameController.text.isNotEmpty ||
        _emailController.text.isNotEmpty ||
        _phoneController.text.isNotEmpty ||
        _dobController.text.isNotEmpty ||
        _selectedGender != null ||
        _joiningDateController.text.isNotEmpty ||
        _selectedDesignationId != null ||
        _managerIds.isNotEmpty ||
        _reportIds.isNotEmpty ||
        _employeePhotoBytes != null ||
        _landmarkController.text.isNotEmpty ||
        _cityController.text.isNotEmpty ||
        _pincodeController.text.isNotEmpty ||
        _selectedState != null ||
        _enrolementNumberController.text.isNotEmpty ||
        _enrolementFileName != null ||
        _adharNumberController.text.isNotEmpty ||
        _adharFileName != null ||
        _emergencyPhoneController.text.isNotEmpty ||
        _selectedRelation != null;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _dobController.dispose();
    _joiningDateController.dispose();
    _landmarkController.dispose();
    _cityController.dispose();
    _pincodeController.dispose();
    _enrolementNumberController.dispose();
    _adharNumberController.dispose();
    _emergencyPhoneController.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    if (_isPickingImage) return;
    setState(() => _isPickingImage = true);

    try {
      final cropped = await pickAndCropImage(
        context,
        preset: ImageCropPreset.profilePhoto,
      );
      if (cropped == null || !mounted) return;
      setState(() => _employeePhotoBytes = cropped.bytes);
    } finally {
      if (mounted) {
        setState(() => _isPickingImage = false);
      }
    }
  }

  Future<void> _pickPdf({required bool isEnrolement}) async {
    setState(() {
      if (isEnrolement) {
        _isPickingEnrolement = true;
      } else {
        _isPickingAdhar = true;
      }
    });

    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
        allowMultiple: false,
      );
      if (result != null && result.files.isNotEmpty && mounted) {
        setState(() {
          if (isEnrolement) {
            _enrolementFileName = result.files.first.name;
            _enrolementFilePath = result.files.first.path;
            _enrolementFileBytes = result.files.first.bytes;
          } else {
            _adharFileName = result.files.first.name;
            _adharFilePath = result.files.first.path;
            _adharFileBytes = result.files.first.bytes;
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          if (isEnrolement) {
            _isPickingEnrolement = false;
          } else {
            _isPickingAdhar = false;
          }
        });
      }
    }
  }

  Future<void> _selectDate(
    TextEditingController controller, {
    DateTime? initialDate,
  }) async {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final date = await showDatePicker(
      context: context,
      initialDate: initialDate ?? DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      initialEntryMode: DatePickerEntryMode.calendarOnly,
      builder: (context, child) {
        return Theme(
          data: theme.copyWith(
            colorScheme: colorScheme.copyWith(
              primary: colorScheme.tertiary,
              onPrimary: colorScheme.onTertiary,
            ),
          ),
          child: child!,
        );
      },
    );
    if (date != null) {
      controller.text =
          "${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}";
    }
  }

  Widget _buildCard({
    required String title,
    required IconData icon,
    required List<Widget> children,
    required ThemeData theme,
    required ColorScheme colorScheme,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: colorScheme.tertiary, size: 20),
              const SizedBox(width: 8),
              Text(
                title,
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
          ...children,
        ],
      ),
    );
  }

  Widget _buildFilePicker({
    required String title,
    required String? fileName,
    required VoidCallback onTap,
    required ThemeData theme,
    required ColorScheme colorScheme,
    bool isLoading = false,
  }) {
    bool isHovered = false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        RichText(
          text: TextSpan(
            text: title,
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
                  height: !AppBreakpoints.isCompact(context) ? 35 : 40,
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
              'Are you sure you want to discard this employee form? All entered data will be lost.',
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        child: Container(
          width: AppBreakpoints.isCompact(context) ? double.infinity : 500,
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
                            Icons.person_add_alt_1_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          'New Employee',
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
                              'Are you sure you want to discard this employee form? All entered data will be lost.',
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

              // Scrollable body
              Expanded(
                child: Form(
                  key: _formKey,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 24,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: _pickImage,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  CircleAvatar(
                                    radius: 55,
                                    backgroundColor: colorScheme.tertiary
                                        .withValues(alpha: 0.2),
                                    backgroundImage: _employeePhotoBytes != null
                                        ? MemoryImage(_employeePhotoBytes!)
                                        : null,
                                    child: _employeePhotoBytes == null
                                        ? Icon(
                                            CupertinoIcons.person_fill,
                                            size: 50,
                                            color: colorScheme.tertiary,
                                          )
                                        : null,
                                  ),
                                  Positioned(
                                    bottom: 0,
                                    right: 0,
                                    child: Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: colorScheme.primary,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: theme.scaffoldBackgroundColor,
                                          width: 3,
                                        ),
                                      ),
                                      child: Icon(
                                        CupertinoIcons.camera_fill,
                                        color: colorScheme.onPrimary,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 32),

                        // Basic Details Card
                        _buildCard(
                          title: 'Basic Details',
                          icon: CupertinoIcons.person_crop_circle_fill,
                          theme: theme,
                          colorScheme: colorScheme,
                          children: [
                            CustomTextField(
                              controller: _nameController,
                              title: 'Name',
                              hintText: 'Enter employee name',
                              validate: true,
                              isRequired: true,
                              capitalization: TextCapitalization.words,
                              isOnlyText: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),
                            CustomDropdown<String>(
                              value: _selectedGender,
                              title: 'Gender',
                              hintText: 'Select Gender',
                              isRequired: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'Male',
                                  child: Text('Male'),
                                ),
                                DropdownMenuItem(
                                  value: 'Female',
                                  child: Text('Female'),
                                ),
                              ],
                              onChanged: (val) {
                                setState(() => _selectedGender = val);
                              },
                            ),
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _emailController,
                              title: 'Email',
                              hintText: 'Enter employee email',
                              validate: true,
                              isRequired: true,
                              isEmail: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _phoneController,
                              title: 'Phone Number',
                              hintText: 'Enter phone number',
                              validate: true,
                              isRequired: true,
                              isPhone: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _dobController,
                              title: 'Date of Birth',
                              hintText: 'DD/MM/YYYY',
                              validate: true,
                              isRequired: true,
                              readOnly: true,
                              showTrailingIcon: true,
                              trailingIcon: CupertinoIcons.calendar,
                              onTap: () => _selectDate(
                                _dobController,
                                initialDate: DateTime(2000),
                              ),
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Employment Details Card
                        _buildCard(
                          title: 'Employment Details',
                          icon: CupertinoIcons.briefcase_fill,
                          theme: theme,
                          colorScheme: colorScheme,
                          children: [
                            CustomTextField(
                              controller: _joiningDateController,
                              title: 'Joining Date',
                              hintText: 'DD/MM/YYYY',
                              validate: true,
                              isRequired: true,
                              readOnly: true,
                              showTrailingIcon: true,
                              trailingIcon: CupertinoIcons.calendar,
                              onTap: () => _selectDate(
                                _joiningDateController,
                                initialDate: DateTime.now(),
                              ),
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),
                            CustomDropdown<String>(
                              value: _selectedDesignationId,
                              title: 'Designation',
                              hintText: 'Select Designation',
                              isRequired: true,
                              showAddButton: true,
                              addButtonText: 'Add Designation',
                              addButtonIcon: Icons.add_circle_outline_rounded,
                              requireConfirmation: false,
                              onAddPressed: _showAddDesignation,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: _allDesignations
                                  .where(
                                    (d) =>
                                        d.designationName
                                            ?.trim()
                                            .toLowerCase() !=
                                        'admin',
                                  )
                                  .map((d) {
                                    return DropdownMenuItem<String>(
                                      value: d.id,
                                      child: Text(d.designationName ?? ''),
                                    );
                                  })
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) {
                                  final selectedDesignation = _allDesignations
                                      .where((d) => d.id == val)
                                      .firstOrNull;
                                  final isAdminSelected =
                                      selectedDesignation?.designationName
                                          ?.trim()
                                          .toLowerCase() ==
                                      'admin';
                                  setState(() {
                                    _selectedDesignationId = val;
                                    _managerIds = [];
                                    _reportIds = {};
                                    if (isAdminSelected) {
                                      _assignableEmployees = [];
                                      _reportCandidates = [];
                                    }
                                  });
                                  if (!isAdminSelected) {
                                    _loadAssignableEmployees(val);
                                  }
                                }
                              },
                            ),
                            if (_selectedDesignationId != null &&
                                !_isAdminDesignationSelected()) ...[
                              const SizedBox(height: 16),
                              MultiSelectDropdown<String>(
                                title: 'Reports To',
                                selectedValues: _managerIds,
                                hintText: _assignableEmployees.isEmpty
                                    ? 'No higher employees available'
                                    : 'Select one or more employees',
                                isRequired: true,
                                showSearch: true,
                                searchHintText: 'Search employees...',
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                displayStringForOption: _userName,
                                chipAvatarBuilder: _employeeChipAvatar,
                                items: _assignableEmployees
                                    .map(
                                      (e) => DropdownMenuItem<String>(
                                        value: e.id,
                                        child: _employeeOption(e),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (values) {
                                  setState(() {
                                    _managerIds = values;
                                    // Someone above the new employee cannot
                                    // also report to them.
                                    _reportIds.removeAll(
                                      ParentGraph.ofUsers(
                                        _firmUsers,
                                      ).ancestorsOfAll(values),
                                    );
                                  });
                                },
                              ),
                              if (_reportCandidates.isNotEmpty) ...[
                                const SizedBox(height: 16),
                                MultiSelectDropdown<String>(
                                  title: 'Who Reports To This Employee',
                                  selectedValues: _reportIds.toList(),
                                  hintText: 'Optional: select employees',
                                  validate: false,
                                  showSearch: true,
                                  searchHintText: 'Search employees...',
                                  fillColor: colorScheme.outline.withValues(
                                    alpha: 0.8,
                                  ),
                                  displayStringForOption: _userName,
                                  chipAvatarBuilder: _employeeChipAvatar,
                                  items: [
                                    for (final e in _reportCandidates)
                                      if (!ParentGraph.ofUsers(_firmUsers)
                                          .ancestorsOfAll(_managerIds)
                                          .contains(e.id))
                                        DropdownMenuItem<String>(
                                          value: e.id,
                                          child: _employeeOption(
                                            e,
                                            subtitle: reportsToLine(
                                              e.managerIdList.map(
                                                (m) => _firmUsers
                                                    .where((u) => u.id == m)
                                                    .firstOrNull
                                                    ?.name,
                                              ),
                                            ),
                                          ),
                                        ),
                                  ],
                                  onChanged: (values) {
                                    setState(() => _reportIds = values.toSet());
                                  },
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Selected employees move under this '
                                  'employee. If they reported to someone '
                                  'above them, that link is replaced.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Identity & Documents Card
                        _buildCard(
                          title: 'Identity & Documents',
                          icon: CupertinoIcons.doc_text_fill,
                          theme: theme,
                          colorScheme: colorScheme,
                          children: [
                            CustomDropdown<bool>(
                              value: _hasEnrolement,
                              title: 'Has Enrolement',
                              hintText: 'Select',
                              isRequired: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: const [
                                DropdownMenuItem<bool>(
                                  value: true,
                                  child: Text('Yes'),
                                ),
                                DropdownMenuItem<bool>(
                                  value: false,
                                  child: Text('No'),
                                ),
                              ],
                              onChanged: (val) {
                                setState(() => _hasEnrolement = val);
                              },
                            ),
                            if (_hasEnrolement == true) ...[
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _enrolementNumberController,
                                title: 'Enrolement Number',
                                hintText: 'Enter enrolement number',
                                validate: true,
                                isRequired: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                              const SizedBox(height: 16),
                              _buildFilePicker(
                                title: 'Enrolement File',
                                fileName: _enrolementFileName,
                                onTap: () => _pickPdf(isEnrolement: true),
                                theme: theme,
                                colorScheme: colorScheme,
                                isLoading: _isPickingEnrolement,
                              ),
                            ],
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _adharNumberController,
                              title: 'Aadhar Number',
                              hintText: 'Enter aadhar number',
                              validate: true,
                              isRequired: true,
                              isOnlyNumber: true,
                              minLength: 12,
                              maxLength: 12,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),
                            _buildFilePicker(
                              title: 'Aadhar File',
                              fileName: _adharFileName,
                              onTap: () => _pickPdf(isEnrolement: false),
                              theme: theme,
                              colorScheme: colorScheme,
                              isLoading: _isPickingAdhar,
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Address Card
                        _buildCard(
                          title: 'Address',
                          icon: CupertinoIcons.location_solid,
                          theme: theme,
                          colorScheme: colorScheme,
                          children: [
                            CustomTextField(
                              controller: _landmarkController,
                              title: 'Landmark',
                              hintText: 'Enter landmark',
                              validate: true,
                              isRequired: true,
                              capitalization: TextCapitalization.words,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _cityController,
                              title: 'City',
                              hintText: 'Enter city',
                              validate: true,
                              isRequired: true,
                              capitalization: TextCapitalization.words,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),
                            CustomDropdown<String>(
                              value: _selectedState,
                              title: 'State',
                              hintText: 'Select State',
                              isRequired: true,
                              showSearch: true,
                              searchHintText: 'Search state...',
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: indianStates.map((s) {
                                return DropdownMenuItem<String>(
                                  value: s,
                                  child: Text(s),
                                );
                              }).toList(),
                              onChanged: (val) {
                                setState(() => _selectedState = val);
                              },
                            ),
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _pincodeController,
                              title: 'Pincode',
                              hintText: 'Enter pincode',
                              validate: true,
                              isRequired: true,
                              isPincode: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Emergency Contact Card
                        _buildCard(
                          title: 'Emergency Contact',
                          icon: CupertinoIcons.phone_fill,
                          theme: theme,
                          colorScheme: colorScheme,
                          children: [
                            CustomTextField(
                              controller: _emergencyPhoneController,
                              title: 'Emergency Phone Number',
                              hintText: 'Enter emergency phone number',
                              validate: true,
                              isRequired: true,
                              isPhone: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),
                            CustomDropdown<String>(
                              value: _selectedRelation,
                              title: 'Relation',
                              hintText: 'Select Relation',
                              isRequired: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'Father',
                                  child: Text('Father'),
                                ),
                                DropdownMenuItem(
                                  value: 'Mother',
                                  child: Text('Mother'),
                                ),
                                DropdownMenuItem(
                                  value: 'Sister',
                                  child: Text('Sister'),
                                ),
                                DropdownMenuItem(
                                  value: 'Brother',
                                  child: Text('Brother'),
                                ),
                                DropdownMenuItem(
                                  value: 'Wife',
                                  child: Text('Wife'),
                                ),
                                DropdownMenuItem(
                                  value: 'Husband',
                                  child: Text('Husband'),
                                ),
                              ],
                              onChanged: (val) {
                                setState(() => _selectedRelation = val);
                              },
                            ),
                          ],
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
                    onPressed: _isSaving ? null : _handleCreateEmployee,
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
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : const Text(
                            'Create Employee',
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
