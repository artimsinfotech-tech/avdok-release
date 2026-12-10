import 'package:material_ui/material_ui.dart';
import '../Common/login_status_tag.dart';
import '../Common/pause_user.dart';
import '../Common/delete_employee.dart';
import '../../../Encryption/e2ee_account_sections.dart';
import '../../../../services/member_pause.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as supa;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:rxdart/rxdart.dart';
import '../../../../database/database.dart';

import '../../../../services/user_service.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/Components/permissions/permissions_list.dart';
import '../../../../services/designation_service.dart';
import '../../../../services/globals.dart';

import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/Components/image_crop/pick_and_crop_image.dart';
import '../../../../Global/widgets/file_viewer.dart';
import '../../../../Global/widgets/custom_textfield.dart';

import '../../../../Global/widgets/custom_dropdown.dart';
import '../Common/add_employee.dart';

import '../Common/edit_user_details.dart';
import '../../../../Global/Components/section_card.dart';
import '../Common/employee_list_user_card.dart';
import '../Common/user_details_document_row.dart';
import '../Common/create_user_dialog.dart';
import '../Common/update_user_email_dialog.dart';
import '../Common_functions/remove_employee_permissions.dart';
import '../../../../Global/Constants/states.dart';
import '../../Payroll/Common/termination_payroll.dart';
import 'package:avdok/services/hierarchy.dart';
import '../../../../Global/Components/hierarchy_canvas.dart';
import '../Common/employee_hierarchy_view.dart';

class CombinedUserData {
  final List<AppUser> employees;
  final List<AppUser> allUsers;
  final List<DesignationData> designations;

  CombinedUserData({
    required this.employees,
    required this.allUsers,
    required this.designations,
  });
}

class UsersOrEmployeeWeb extends StatefulWidget {
  const UsersOrEmployeeWeb({super.key});

  @override
  State<UsersOrEmployeeWeb> createState() => _UsersOrEmployeeWebState();
}

class _UsersOrEmployeeWebState extends State<UsersOrEmployeeWeb> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _statusFilter = 'Active';
  AppUser? _selectedEmp;

  /// General (card list) or Hierarchy (org chart) view of the left panel.
  bool _hierarchyView = false;
  late FocusNode _searchFocusNode;
  late Stream<CombinedUserData> _combinedStream;
  bool _isEditingName = false;
  late TextEditingController _nameController;
  late FocusNode _nameFocusNode;
  bool _isUploadingImage = false;
  bool _isTerminating = false;

  @override
  void initState() {
    super.initState();
    _searchFocusNode = FocusNode();
    _nameController = TextEditingController();
    _nameFocusNode = FocusNode();
    _nameFocusNode.addListener(() {
      if (!_nameFocusNode.hasFocus && _isEditingName) {
        _saveNameEdit();
      }
    });
    selectedTabId.addListener(_handleTabChange);

    _combinedStream = CombineLatestStream.combine3(
      UserService.streamUsers(),
      UserService.streamAllUsers(),
      DesignationService.streamDesignations(),
      (employees, allUsers, designations) => CombinedUserData(
        employees: employees,
        allUsers: allUsers,
        designations: designations,
      ),
    ).asBroadcastStream();

    if (selectedTabId.value == 'users_employees') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _searchFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _nameController.dispose();
    _nameFocusNode.dispose();
    _searchFocusNode.dispose();
    selectedTabId.removeListener(_handleTabChange);
    super.dispose();
  }

  String? _formatDate(DateTime? date) {
    if (date == null) {
      return null;
    }
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  void _showEditPersonalDialog(
    BuildContext context,
    AppUser user,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    EditUserDetails.show(
      context: context,
      user: user,
      colorScheme: colorScheme,
      textTheme: textTheme,
      mode: EditUserDetailsMode.personal,
      onSave: () {
        if (mounted) {
          setState(() {});
        }
      },
    );
  }

  void _showEditAddressDialog(
    BuildContext context,
    AppUser user,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    EditUserDetails.show(
      context: context,
      user: user,
      colorScheme: colorScheme,
      textTheme: textTheme,
      mode: EditUserDetailsMode.address,
      states: indianStates,
      onSave: () {
        if (mounted) {
          setState(() {});
        }
      },
    );
  }

  void _showEditEmergencyContactDialog(
    BuildContext context,
    AppUser user,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    EditUserDetails.show(
      context: context,
      user: user,
      colorScheme: colorScheme,
      textTheme: textTheme,
      mode: EditUserDetailsMode.emergencyContact,
      onSave: () {
        if (mounted) {
          setState(() {});
        }
      },
    );
  }

  void _showEditIdentityDocumentsDialog(
    BuildContext context,
    AppUser user,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    EditUserDetails.show(
      context: context,
      user: user,
      colorScheme: colorScheme,
      textTheme: textTheme,
      mode: EditUserDetailsMode.identityDocuments,
      onSave: () {
        if (mounted) {
          setState(() {});
        }
      },
    );
  }

  void _showEditAadharDocumentsDialog(
    BuildContext context,
    AppUser user,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    EditUserDetails.show(
      context: context,
      user: user,
      colorScheme: colorScheme,
      textTheme: textTheme,
      mode: EditUserDetailsMode.aadharDocuments,
      onSave: () {
        if (mounted) {
          setState(() {});
        }
      },
    );
  }

  void _showEditEmploymentDialog(
    BuildContext context,
    AppUser user,
    ColorScheme colorScheme,
    TextTheme textTheme,
    List<DesignationData> designations,
    List<AppUser> allUsers,
  ) {
    EditUserDetails.show(
      context: context,
      user: user,
      colorScheme: colorScheme,
      textTheme: textTheme,
      mode: EditUserDetailsMode.employment,
      designations: designations,
      allUsers: allUsers,
      onSave: () {
        if (mounted) {
          setState(() {});
        }
      },
    );
  }

  /// Org chart (shared with the phone page). Selection drives the details
  /// panel, like the card list; the first search match is selected when
  /// nothing is.
  Widget _buildHierarchy({
    required List<AppUser> employees,
    required List<AppUser> allUsers,
    required List<DesignationData> designations,
    required List<AppUser> searchMatches,
  }) {
    if (_selectedEmp == null && searchMatches.isNotEmpty) {
      _selectedEmp = searchMatches.first;
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: EmployeeHierarchyView(
        employees: employees,
        allUsers: allUsers,
        designations: designations,
        statusFilter: _statusFilter,
        searchQuery: _searchQuery,
        selectedId: _selectedEmp?.id,
        onSelect: (u) => setState(() => _selectedEmp = u),
      ),
    );
  }

  Widget _buildUserCard(
    BuildContext context, {
    required AppUser user,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required bool isLoading,
    required List<AppUser> allUsers,
    required List<DesignationData> designations,
    bool isSelected = false,
  }) {
    return EmployeeListUserCard(
      user: user,
      colorScheme: colorScheme,
      textTheme: textTheme,
      isLoading: isLoading,
      allUsers: allUsers,
      designations: designations,
      isSelected: isSelected,
    );
  }

  Stream<List<Permission>> _fetchPermissions(
    String? employeeId,
    String? designationId,
  ) {
    if (designationId == null || designationId.isEmpty) {
      return Stream.value([]);
    }
    final db = AppDatabase.instance;
    final t = db.permissions;
    final query = db.select(t)
      ..where(
        (t) => Expression.and([
          Expression.or([
            t.dsgId.equals(designationId),
            if (employeeId != null) t.empId.equals(employeeId),
          ]),
          Expression.or([t.rowDeleted.equals(false), t.rowDeleted.isNull()]),
        ]),
      )
      ..orderBy([
        (t) => OrderingTerm.desc(t.updatedAt),
        (t) => OrderingTerm.desc(t.createdAt),
      ]);
    return query.watch();
  }

  Future<void> _triggerPermissionSync(List<SyncOp> ops) async {
    await LocalToCloud.syncData(ops: ops);
  }

  Widget _buildDocumentRow({
    required BuildContext context,
    required String label,
    required String? value,
    required String? filePath,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required String? employeeName,
    VoidCallback? onEdit,
    bool terminated = false,
  }) {
    return UserDetailsDocumentRow(
      label: label,
      value: value,
      filePath: filePath,
      colorScheme: colorScheme,
      textTheme: textTheme,
      employeeName: employeeName,
      onEdit: onEdit,
      terminated: terminated,
    );
  }

  Widget _buildUserDetailsSectionCard({
    required BuildContext context,
    required String title,
    required IconData icon,
    required List<Widget> children,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    VoidCallback? onEdit,
    VoidCallback? onAction,
    String? actionTooltip,
    IconData? actionIcon,
    String? actionLabel,
  }) {
    return SectionCard(
      title: title,
      icon: icon,
      onEdit: onEdit,
      onAction: onAction,
      actionTooltip: actionTooltip,
      actionIcon: actionIcon,
      actionLabel: actionLabel,
      children: children,
    );
  }

  void _showCreateUserDialog(
    BuildContext context,
    ColorScheme colorScheme,
    String? initialEmail,
  ) {
    CreateUserDialog.show(
      context: context,
      colorScheme: colorScheme,
      selectedEmp: _selectedEmp!,
      initialEmail: initialEmail,
      onUserCreated: () {
        if (mounted) {
          setState(() {});
        }
      },
    );
  }

  void _showUpdateEmailDialog(
    BuildContext context,
    ColorScheme colorScheme,
    String? initialEmail,
  ) {
    if (_selectedEmp == null) return;
    UpdateUserEmailDialog.show(
      context: context,
      colorScheme: colorScheme,
      selectedEmp: _selectedEmp!,
      initialEmail: initialEmail,
      onEmailUpdated: () {
        if (mounted) {
          setState(() {});
        }
      },
    );
  }

  Future<void> _saveNameEdit() async {
    if (!Globals.checkInternetWithToast()) return;
    if (!_isEditingName) return;

    final newName = _nameController.text.trim();
    if (newName.isEmpty) {
      ToastService.show('Name cannot be empty', type: ToastType.error);
      return;
    }

    setState(() {
      _isEditingName = false;
    });

    if (_selectedEmp != null && newName != _selectedEmp!.name) {
      // Run sync in the background so it doesn't wait for cloud save
      LocalToCloud.syncData(
        ops: [
          SyncOp(
            tableName: 'users',
            type: SyncType.update,
            data: {'id': _selectedEmp!.id, 'name': newName},
            description: 'Updated name for employee: $newName',
          ),
        ],
        onPop: () {
          ToastService.show('Name updated successfully');
        },
      );
    }
  }

  Future<void> _pickAndUploadImage() async {
    if (_isUploadingImage) return;
    if (!Globals.checkInternetWithToast()) return;
    if (_selectedEmp == null) return;

    try {
      setState(() => _isUploadingImage = true);
      // Give the UI a chance to repaint the spinner before blocking work
      await Future.delayed(const Duration(milliseconds: 50));
      if (!mounted) return;

      final cropped = await pickAndCropImage(
        context,
        preset: ImageCropPreset.profilePhoto,
      );

      if (!mounted) return;

      if (cropped == null) {
        setState(() => _isUploadingImage = false);
        return;
      }

      final Uint8List fileToUpload = cropped.bytes;
      final extension = cropped.extension;
      final fileName =
          'user_image_${_selectedEmp!.id}_${DateTime.now().millisecondsSinceEpoch}.$extension';
      final storagePath = 'userImage/$fileName';

      if (!mounted) return;

      await LocalToCloud.syncData(
        context: context,
        popOnSuccess: false,
        ops: [
          SyncOp(
            tableName: 'users',
            type: SyncType.update,
            deleteOldFile: true,
            data: {'id': _selectedEmp!.id},
            description:
                'Updated profile image for employee: ${_selectedEmp!.name}',
            files: [
              FileUploadInfo(
                fieldName: 'user_image',
                storagePath: storagePath,
                file: fileToUpload,
                fileExtension: extension,
              ),
            ],
          ),
        ],
      );

      if (mounted) {
        ToastService.show(
          'Updated profile image successfully',
          type: ToastType.success,
        );
      }
    } catch (e) {
      debugPrint('Error picking/uploading image: $e');
      if (mounted) {
        ToastService.show('Failed to update image', type: ToastType.error);
      }
    } finally {
      if (mounted) {
        setState(() => _isUploadingImage = false);
      }
    }
  }

  Widget _buildSelectedUserDetails(
    BuildContext context, {
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required List<DesignationData> designations,
    required List<AppUser> allUsers,
  }) {
    final user = _selectedEmp!;

    Widget detailRow(String label, String? value, {IconData? icon}) {
      if (value == null || value.isEmpty) {
        return const SizedBox.shrink();
      }
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: colorScheme.primary),
              const SizedBox(width: 8),
            ],
            SizedBox(
              width: 120,
              child: Text(
                label,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Expanded(
              child: Text(
                value,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final designationName = designations
        .where((d) => d.id == user.designationId)
        .firstOrNull
        ?.designationName;
    final assignedToNames = [
      for (final id in user.managerIdList)
        ?allUsers.where((u) => u.id == id).firstOrNull?.name,
    ];
    final assignedToName = assignedToNames.isEmpty
        ? null
        : assignedToNames.join(', ');

    final hasEmergencyContact =
        (user.emargencyPhoneNumber?.isNotEmpty ?? false) ||
        (user.emargencyRelation?.isNotEmpty ?? false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Avatar + Name header
        Container(
          margin: const EdgeInsets.only(bottom: 24),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.8),
            ),
          ),
          child: Row(
            children: [
              Stack(
                children: [
                  CircleAvatar(
                    radius: 36,
                    backgroundColor: colorScheme.primary.withValues(alpha: 0.1),
                    backgroundImage:
                        _selectedEmp?.userImage != null &&
                            _selectedEmp!.userImage!.isNotEmpty
                        ? storageImageProvider(_selectedEmp!.userImage!)
                        : null,
                    child:
                        _selectedEmp?.userImage == null ||
                            _selectedEmp!.userImage!.isEmpty
                        ? Icon(
                            CupertinoIcons.person_fill,
                            color: colorScheme.primary,
                            size: 36,
                          )
                        : null,
                  ),
                  if (user.terminated == false)
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Container(
                        decoration: BoxDecoration(
                          color: colorScheme.primary,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: colorScheme.surface,
                            width: 2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.1),
                              blurRadius: 4,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: IconButton(
                          onPressed: _isUploadingImage
                              ? null
                              : _pickAndUploadImage,
                          icon: _isUploadingImage
                              ? SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: colorScheme.onPrimary,
                                  ),
                                )
                              : Icon(
                                  CupertinoIcons.camera_fill,
                                  size: 14,
                                  color: colorScheme.onPrimary,
                                ),
                          padding: const EdgeInsets.all(6),
                          constraints: const BoxConstraints(),
                          tooltip: 'Change Image',
                          mouseCursor: SystemMouseCursors.click,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _isEditingName
                        ? Row(
                            children: [
                              Expanded(
                                child: CustomTextField(
                                  controller: _nameController,
                                  focusNode: _nameFocusNode,
                                  hintText: 'Enter name',
                                  autofocus: true,
                                  fillColor: colorScheme.primary.withValues(
                                    alpha: 0.05,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                icon: const Icon(
                                  CupertinoIcons.check_mark,
                                  size: 18,
                                ),
                                color: Colors.green,
                                onPressed: () => _saveNameEdit(),
                                padding: const EdgeInsets.all(6),
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              Text(
                                user.name ?? 'No Name',
                                style: textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (user.terminated == false)
                                IconButton(
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 18,
                                  ),
                                  color: colorScheme.primary,
                                  padding: const EdgeInsets.all(6),
                                  constraints: const BoxConstraints(),
                                  onPressed: () {
                                    setState(() {
                                      _nameController.text = user.name ?? '';
                                      _isEditingName = true;
                                    });
                                  },
                                ),
                            ],
                          ),
                    const SizedBox(height: 4),
                    if (user.email != null)
                      Row(
                        children: [
                          Text(
                            user.email!,
                            style: textTheme.titleSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (user.terminated == false)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: user.emailVerifiedForEmp
                                    ? Colors.green.withValues(alpha: 0.1)
                                    : Colors.orange.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: user.emailVerifiedForEmp
                                      ? Colors.green.withValues(alpha: 0.5)
                                      : Colors.orange.withValues(alpha: 0.5),
                                  width: 0.5,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    user.emailVerifiedForEmp
                                        ? Icons.verified
                                        : Icons.pending_outlined,
                                    size: 10,
                                    color: user.emailVerifiedForEmp
                                        ? Colors.green
                                        : Colors.orange,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    user.emailVerifiedForEmp
                                        ? 'Verified'
                                        : 'Not Verified',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: user.emailVerifiedForEmp
                                          ? Colors.green
                                          : Colors.orange,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (user.terminated == true) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.red.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: Colors.red.withValues(alpha: 0.5),
                                  width: 0.5,
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.cancel_outlined,
                                    size: 10,
                                    color: Colors.red,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'Terminated',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.red,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // User Settings Card
        const SizedBox(height: 16),
        _buildUserDetailsSectionCard(
          context: context,
          title: 'User Settings',
          icon: Icons.manage_accounts_outlined,
          colorScheme: colorScheme,
          textTheme: textTheme,
          children: [
            if (user.isUser == true) ...[
              if (user.terminated == false) LoginStatusTag(userId: user.userId),
              if (user.terminated == false) PausedTag(memberId: user.id),
              if (user.terminated == false)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  // Wrap, so the buttons flow onto a new line when the
                  // details panel is narrow.
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ElevatedButton.icon(
                        icon: _isTerminating
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.block, size: 16),
                        label: Text(
                          _isTerminating ? 'Terminating...' : 'Terminate User',
                        ),
                        style: ElevatedButton.styleFrom(
                          foregroundColor: Colors.white,
                          backgroundColor: colorScheme.error,
                          enabledMouseCursor: SystemMouseCursors.click,
                        ),
                        onPressed: _isTerminating
                            ? null
                            : () async {
                                final confirmed = await confirmWithPassword(
                                  context,
                                  icon: Icons.block,
                                  title: 'Terminate User',
                                  message:
                                      'Are you sure you want to terminate "${user.name}"? This action is irreversible. Enter your password to confirm.',
                                  actionLabel: 'Terminate',
                                  destructive: true,
                                  action: MemberPause.checkPassword,
                                );

                                if (confirmed != true || !context.mounted) {
                                  return;
                                }

                                // Unpaid payroll: ask whether to generate and
                                // settle it or dismiss it. Backing out here
                                // cancels the termination.
                                final terminatedAt = DateTime.now();
                                setState(() => _isTerminating = true);
                                TerminationPayrollDecision? payrollDecision;
                                try {
                                  payrollDecision =
                                      await askTerminationPayrollChoice(
                                        context,
                                        employee: user,
                                        terminationDate: terminatedAt,
                                      );
                                } catch (e) {
                                  if (mounted) {
                                    ToastService.show(
                                      'Failed to check payroll: $e',
                                      type: ToastType.error,
                                    );
                                  }
                                }
                                if (payrollDecision == null || !mounted) {
                                  if (mounted) {
                                    setState(() => _isTerminating = false);
                                  }
                                  return;
                                }

                                {
                                  try {
                                    // 1. Call Edge Function
                                    await supa
                                        .Supabase
                                        .instance
                                        .client
                                        .functions
                                        .invoke(
                                          'deleteUser',
                                          body: {'id': user.userId},
                                        );

                                    // 2. Update database via LocalToCloud
                                    if (context.mounted) {
                                      await LocalToCloud.syncData(
                                        context: context,
                                        ops: [
                                          SyncOp(
                                            tableName: 'users',
                                            type: SyncType.update,
                                            data: {
                                              'id': user.id,
                                              'user_id': null,
                                              'user': false,
                                              'terminated_at': terminatedAt
                                                  .toUtc()
                                                  .toIso8601String(),
                                              'terminated': true,
                                              'email_verified_for_emp': false,
                                              // Last day worked (date-only),
                                              // only when payroll is settled.
                                              if (payrollDecision
                                                      .lastWorkingDate
                                                  case final lwd?)
                                                'last_working_date': lwd
                                                    .toIso8601String()
                                                    .substring(0, 10),
                                            },
                                            description:
                                                'Terminated user: ${user.name}',
                                          ),
                                        ],
                                        popOnSuccess: false,
                                      );
                                    }

                                    // 3. Generate and settle the pending
                                    // payroll when the admin chose to.
                                    final lastWorked =
                                        payrollDecision.lastWorkingDate;
                                    if (payrollDecision.choice ==
                                            TerminationPayrollChoice
                                                .generateAndSettle &&
                                        lastWorked != null &&
                                        context.mounted) {
                                      final settled =
                                          await settleTerminatedPayroll(
                                            context,
                                            employee: user,
                                            lastWorkingDate: lastWorked,
                                          );
                                      if (mounted) {
                                        ToastService.show(
                                          settled
                                              ? 'Payroll generated and settled'
                                              : 'Could not settle all payroll. Generate the rest from the Payroll tab.',
                                          type: settled
                                              ? ToastType.success
                                              : ToastType.error,
                                        );
                                      }
                                    }

                                    if (mounted) {
                                      ToastService.show(
                                        'User terminated successfully',
                                        type: ToastType.success,
                                      );
                                    }
                                  } catch (e) {
                                    if (mounted) {
                                      ToastService.show(
                                        'Failed to terminate user: $e',
                                        type: ToastType.error,
                                      );
                                    }
                                  } finally {
                                    if (mounted) {
                                      setState(() {
                                        _isTerminating = false;
                                      });
                                    }
                                  }
                                }
                              },
                      ),
                      // Only when it can show: an empty child would still
                      // take Wrap spacing.
                      if (canPauseUser(user)) PauseUserButton(user: user),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          enabledMouseCursor: SystemMouseCursors.click,
                        ),
                        icon: const Icon(Icons.email_outlined, size: 16),
                        label: const Text('Change Email'),
                        onPressed: () {
                          _showUpdateEmailDialog(
                            context,
                            colorScheme,
                            user.email,
                          );
                        },
                      ),
                    ],
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'This user is terminated.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.error,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              if (user.terminated == true && canDeleteEmployee(user))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: DeleteEmployeeButton(
                      employee: user,
                      onDeleted: () {
                        if (mounted) setState(() => _selectedEmp = null);
                      },
                    ),
                  ),
                ),
            ] else ...[
              if (user.terminated == true)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'This employee is terminated.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.error,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.person_add_alt_1_outlined, size: 16),
                    label: const Text('Create as User'),
                    onPressed: () {
                      _showCreateUserDialog(context, colorScheme, user.email);
                    },
                  ),
                ),
              if (canDeleteEmployee(user))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: DeleteEmployeeButton(
                      employee: user,
                      onDeleted: () {
                        if (mounted) setState(() => _selectedEmp = null);
                      },
                    ),
                  ),
                ),
            ],
          ],
        ),

        const SizedBox(height: 16),
        _buildUserDetailsSectionCard(
          context: context,
          title: 'Personal Information',
          icon: Icons.person_outline,
          colorScheme: colorScheme,
          textTheme: textTheme,
          onEdit: user.terminated == true
              ? null
              : () {
                  _showEditPersonalDialog(
                    context,
                    user,
                    colorScheme,
                    textTheme,
                  );
                },
          children: [
            detailRow('Employee ID', user.employeeId),
            detailRow('Phone', user.phoneNumber),
            detailRow('Gender', user.gender),
            detailRow('Date of Birth', _formatDate(user.dob)),
          ],
        ),

        const SizedBox(height: 16),
        // Employment Details Card
        _buildUserDetailsSectionCard(
          context: context,
          title: 'Employment Details',
          icon: Icons.work_outline,
          colorScheme: colorScheme,
          textTheme: textTheme,
          onEdit: user.terminated == true
              ? null
              : () {
                  _showEditEmploymentDialog(
                    context,
                    user,
                    colorScheme,
                    textTheme,
                    designations,
                    allUsers,
                  );
                },
          children: [
            detailRow('Joining Date', _formatDate(user.joiningDate)),
            detailRow('Designation', designationName),
            detailRow('Assigned To', assignedToName),
          ],
        ),

        const SizedBox(height: 16),
        // Address Details Card
        _buildUserDetailsSectionCard(
          context: context,
          title: 'Address Details',
          icon: Icons.location_on_outlined,
          colorScheme: colorScheme,
          textTheme: textTheme,
          onEdit: user.terminated == true
              ? null
              : () {
                  _showEditAddressDialog(context, user, colorScheme, textTheme);
                },
          children: [
            detailRow('Landmark', user.landmark),
            detailRow('City', user.city),
            detailRow('State', user.state),
            detailRow('Pincode', user.pincode),
          ],
        ),

        const SizedBox(height: 16),
        // Identity Documents Card
        _buildUserDetailsSectionCard(
          context: context,
          title: 'Identity Documents',
          icon: Icons.badge_outlined,
          colorScheme: colorScheme,
          textTheme: textTheme,
          children: [
            _buildDocumentRow(
              context: context,
              label: 'Enrolment No.',
              value: user.enrolementNumber,
              filePath: user.enrolementFilePath,
              colorScheme: colorScheme,
              textTheme: textTheme,
              employeeName: user.name,
              terminated: user.terminated == true,
              onEdit: user.terminated == true
                  ? null
                  : () {
                      _showEditIdentityDocumentsDialog(
                        context,
                        user,
                        colorScheme,
                        textTheme,
                      );
                    },
            ),
            _buildDocumentRow(
              context: context,
              label: 'Aadhar No.',
              value: user.adharNumber,
              filePath: user.adharFilePath,
              colorScheme: colorScheme,
              textTheme: textTheme,
              employeeName: user.name,
              terminated: user.terminated == true,
              onEdit: user.terminated == true
                  ? null
                  : () {
                      _showEditAadharDocumentsDialog(
                        context,
                        user,
                        colorScheme,
                        textTheme,
                      );
                    },
            ),
          ],
        ),

        // Emergency Contact Card (if any)
        if (user.isUser == true && hasEmergencyContact) ...[
          const SizedBox(height: 16),
          _buildUserDetailsSectionCard(
            context: context,
            title: 'Emergency Contact',
            icon: Icons.emergency_outlined,
            colorScheme: colorScheme,
            textTheme: textTheme,
            onEdit: user.terminated == true
                ? null
                : () {
                    _showEditEmergencyContactDialog(
                      context,
                      user,
                      colorScheme,
                      textTheme,
                    );
                  },
            children: [
              detailRow('Emergency Phone', user.emargencyPhoneNumber),
              detailRow('Relation', user.emargencyRelation),
            ],
          ),
        ],

        // Employment Status Card (if terminated)
        if (user.terminated) ...[
          const SizedBox(height: 16),
          _buildUserDetailsSectionCard(
            context: context,
            title: 'Employment Status',
            icon: Icons.work_off_outlined,
            colorScheme: colorScheme,
            textTheme: textTheme,
            children: [
              detailRow('Terminated On', _formatDate(user.terminatedAt)),
            ],
          ),
        ],

        // Permissions Card
        if (user.isUser == true) ...[
          const SizedBox(height: 16),
          _buildUserDetailsSectionCard(
            context: context,
            title: 'Permissions',
            icon: Icons.admin_panel_settings_outlined,
            colorScheme: colorScheme,
            textTheme: textTheme,
            onAction:
                user.designationId != null && user.designationId!.isNotEmpty
                ? () => removeEmployeeSpecificPermissions(
                    context: context,
                    userId: user.userId,
                  )
                : null,
            actionTooltip:
                user.designationId != null && user.designationId!.isNotEmpty
                ? 'Reset to designation-based permissions'
                : 'No designation assigned',
            actionIcon: Icons.settings_backup_restore_outlined,
            actionLabel:
                user.designationId != null && user.designationId!.isNotEmpty
                ? 'Reset Permissions'
                : null,
            children: [
              user.designationId == null || user.designationId!.isEmpty
                  ? Center(
                      child: Text(
                        'No designation assigned to this user',
                        style: textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : PermissionsList(
                      employeeId: user.userId,
                      entityName: user.name,
                      designationId: user.designationId,
                      fetchPermissions: _fetchPermissions,
                      triggerSync: _triggerPermissionSync,
                      resolveFirmId: () => Globals.firmDetails?.id,
                    ),
            ],
          ),
        ],
      ],
    );
  }

  void _showAddEmployeeDrawer(BuildContext context) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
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
              child: AddEmployee(
                onCreated: () {
                  Navigator.of(context).pop();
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
  }

  void _handleTabChange() {
    if (selectedTabId.value == 'users_employees' && mounted) {
      setState(() {
        _selectedEmp = null;
      });
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && selectedTabId.value == 'users_employees') {
          FocusScope.of(context).requestFocus(_searchFocusNode);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.people_rounded,
                    size: 28,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Users / Employees',
                    style: textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: colorScheme.onSurface,
                      letterSpacing: -0.5,
                    ),
                  ),
                ],
              ),
              ElevatedButton.icon(
                onPressed: () {
                  if (!Globals.checkInternetWithToast()) return;
                  _showAddEmployeeDrawer(context);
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
                  'New Employee',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          Expanded(
            child: StreamBuilder<CombinedUserData>(
              stream: _combinedStream,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting &&
                    !snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final employees = snapshot.data?.employees ?? [];
                final allUsers = snapshot.data?.allUsers ?? [];
                final designations = snapshot.data?.designations ?? [];

                // Refresh _selectedEmp from the fresh data if it exists
                if (_selectedEmp != null) {
                  final freshEmp = employees
                      .where((e) => e.id == _selectedEmp!.id)
                      .firstOrNull;
                  if (freshEmp != null) {
                    _selectedEmp = freshEmp;
                  }
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: _hierarchyView ? 3 : 1,
                      child: Column(
                        children: [
                          Expanded(
                            flex: 3,
                            child: Container(
                              height: double.infinity,
                              decoration: BoxDecoration(
                                color: colorScheme.outline.withValues(
                                  alpha: 0.4,
                                ),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: colorScheme.outline.withValues(
                                    alpha: 0.8,
                                  ),
                                ),
                              ),
                              child: Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      16,
                                      16,
                                      0,
                                    ),
                                    child: HierarchyViewSwitch(
                                      hierarchy: _hierarchyView,
                                      onChanged: (v) =>
                                          setState(() => _hierarchyView = v),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: CustomTextField(
                                            controller: _searchController,
                                            focusNode: _searchFocusNode,
                                            hintText:
                                                'Search users / employees...',
                                            showLeadingIcon: true,
                                            leadingIcon: CupertinoIcons.search,
                                            fillColor: colorScheme.primary
                                                .withValues(alpha: 0.05),
                                            onChanged: (value) {
                                              setState(() {
                                                _searchQuery = value
                                                    .toLowerCase();
                                                // The org chart keeps every
                                                // node (search only fades the
                                                // rest), so keep the selection.
                                                if (!_hierarchyView) {
                                                  _selectedEmp = null;
                                                }
                                              });
                                            },
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        SizedBox(
                                          width: 150,
                                          child: CustomDropdown<String>(
                                            value: _statusFilter,
                                            hintText: 'Status',
                                            items:
                                                <String>[
                                                  'Active',
                                                  'Terminated',
                                                ].map<DropdownMenuItem<String>>(
                                                  (String value) {
                                                    return DropdownMenuItem<
                                                      String
                                                    >(
                                                      value: value,
                                                      child: Text(value),
                                                    );
                                                  },
                                                ).toList(),
                                            onChanged: (String? newValue) {
                                              if (newValue != null) {
                                                setState(() {
                                                  _statusFilter = newValue;
                                                  _selectedEmp = null;
                                                });
                                              }
                                            },
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Expanded(
                                    child: (() {
                                      final filteredUsers = employees.where((
                                        u,
                                      ) {
                                        final isTerminated = u.terminated;
                                        final matchesStatus =
                                            _statusFilter == 'Active'
                                            ? !isTerminated
                                            : isTerminated;
                                        final name = (u.name ?? '')
                                            .toLowerCase();
                                        final email = (u.email ?? '')
                                            .toLowerCase();
                                        final matchesSearch =
                                            _searchQuery.isEmpty ||
                                            name.contains(_searchQuery) ||
                                            email.contains(_searchQuery);
                                        return matchesStatus && matchesSearch;
                                      }).toList();

                                      // Sort by assignedTo hierarchy (BFS tree order)
                                      final sortedUsers = <AppUser>[];
                                      final userMap = <String, AppUser>{
                                        for (final u in filteredUsers) u.id: u,
                                      };
                                      final queue = <AppUser>[
                                        ...filteredUsers.where(
                                          (u) => !u.managerIdList.any(
                                            userMap.containsKey,
                                          ),
                                        ),
                                      ];
                                      final visited = <String?>{};
                                      while (queue.isNotEmpty) {
                                        final current = queue.removeAt(0);
                                        if (visited.contains(current.id)) {
                                          continue;
                                        }
                                        visited.add(current.id);
                                        sortedUsers.add(current);
                                        final children = filteredUsers
                                            .where(
                                              (u) =>
                                                  u.managerIdList.contains(
                                                    current.id,
                                                  ) &&
                                                  !visited.contains(u.id),
                                            )
                                            .toList();
                                        queue.insertAll(0, children);
                                      }
                                      // Add any remaining (circular refs safety)
                                      for (final u in filteredUsers) {
                                        if (!visited.contains(u.id)) {
                                          sortedUsers.add(u);
                                        }
                                      }

                                      if (_hierarchyView) {
                                        return _buildHierarchy(
                                          employees: employees,
                                          allUsers: allUsers,
                                          designations: designations,
                                          searchMatches: sortedUsers,
                                        );
                                      }

                                      if (filteredUsers.isEmpty) {
                                        return Center(
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              top: 40,
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  _searchQuery.isEmpty
                                                      ? Icons
                                                            .folder_open_outlined
                                                      : Icons
                                                            .search_off_outlined,
                                                  size: 48,
                                                  color: colorScheme.primary
                                                      .withValues(alpha: 0.3),
                                                ),
                                                const SizedBox(height: 16),
                                                Text(
                                                  _searchQuery.isEmpty
                                                      ? 'No users / employees found'
                                                      : 'No results for "$_searchQuery"',
                                                  style: textTheme.bodyMedium
                                                      ?.copyWith(
                                                        color: colorScheme
                                                            .primary
                                                            .withValues(
                                                              alpha: 0.3,
                                                            ),
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      }

                                      if (_selectedEmp == null &&
                                          sortedUsers.isNotEmpty) {
                                        _selectedEmp = sortedUsers[0];
                                      }

                                      return ListView.builder(
                                        padding: const EdgeInsets.only(
                                          left: 16,
                                          right: 16,
                                          bottom: 16,
                                        ),
                                        itemCount: sortedUsers.length,
                                        itemBuilder: (context, index) {
                                          final user = sortedUsers[index];
                                          return InkWell(
                                            key: ValueKey(user.id),
                                            onTap: () {
                                              setState(() {
                                                _selectedEmp = user;
                                              });
                                            },
                                            mouseCursor:
                                                SystemMouseCursors.click,
                                            hoverColor: Colors.transparent,
                                            splashColor: Colors.transparent,
                                            highlightColor: Colors.transparent,
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                            child: _buildUserCard(
                                              context,
                                              user: user,
                                              colorScheme: colorScheme,
                                              textTheme: textTheme,
                                              isLoading: false,
                                              allUsers: allUsers,
                                              designations: designations,
                                              isSelected:
                                                  _selectedEmp?.id == user.id,
                                            ),
                                          );
                                        },
                                      );
                                    })(),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      flex: _hierarchyView ? 2 : 1,
                      child: Container(
                        padding: const EdgeInsets.all(0),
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
                                    Icons.person_outline_rounded,
                                    color: colorScheme.primary,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    'User Details',
                                    style: textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: _selectedEmp == null
                                  ? Center(
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.ads_click_outlined,
                                            size: 48,
                                            color: colorScheme.primary
                                                .withValues(alpha: 0.3),
                                          ),
                                          const SizedBox(height: 16),
                                          Text(
                                            'No user / employee selected',
                                            style: textTheme.bodyLarge
                                                ?.copyWith(
                                                  color: colorScheme.primary
                                                      .withValues(alpha: 0.3),
                                                  fontWeight: FontWeight.w500,
                                                ),
                                          ),
                                        ],
                                      ),
                                    )
                                  : SingleChildScrollView(
                                      child: Padding(
                                        padding: const EdgeInsets.all(24),
                                        child: _buildSelectedUserDetails(
                                          context,
                                          colorScheme: colorScheme,
                                          textTheme: textTheme,
                                          designations: designations,
                                          allUsers: allUsers,
                                        ),
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
