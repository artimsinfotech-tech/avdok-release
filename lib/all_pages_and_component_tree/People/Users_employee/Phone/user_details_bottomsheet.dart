import 'package:material_ui/material_ui.dart';
import '../Common/login_status_tag.dart';
import '../Common/pause_user.dart';
import '../Common/delete_employee.dart';
import '../../../Encryption/e2ee_account_sections.dart';
import '../../../../services/member_pause.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:supabase_flutter/supabase_flutter.dart' as supa;

import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/Components/image_crop/pick_and_crop_image.dart';
import '../../../../Global/widgets/file_viewer.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/Constants/states.dart';
import '../../Payroll/Common/termination_payroll.dart';
import '../../../../Global/Components/permissions/permissions_list.dart';

import '../Common/edit_user_details.dart';
import '../../../../Global/Components/section_card.dart';
import '../Common/user_details_document_row.dart';
import '../Common/create_user_dialog.dart';
import '../Common/update_user_email_dialog.dart';
import '../Common_functions/remove_employee_permissions.dart';
import 'package:avdok/services/hierarchy.dart';

class UserDetailsBottomSheet extends StatefulWidget {
  final AppUser user;
  final List<DesignationData> designations;
  final List<AppUser> allUsers;

  const UserDetailsBottomSheet({
    super.key,
    required this.user,
    required this.designations,
    required this.allUsers,
  });

  @override
  State<UserDetailsBottomSheet> createState() => _UserDetailsBottomSheetState();
}

class _UserDetailsBottomSheetState extends State<UserDetailsBottomSheet> {
  bool _isEditingName = false;
  late TextEditingController _nameController;
  late FocusNode _nameFocusNode;
  bool _isUploadingImage = false;
  bool _isTerminating = false;
  String? _latestName;
  late Stream<AppUser> _userStream;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.user.name);
    _nameFocusNode = FocusNode();
    _nameFocusNode.addListener(() {
      if (!_nameFocusNode.hasFocus && _isEditingName) {
        _saveNameEdit();
      }
    });

    _userStream = (AppDatabase.instance.select(
      AppDatabase.instance.appUsers,
    )..where((u) => u.id.equals(widget.user.id))).watchSingle();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _nameFocusNode.dispose();
    super.dispose();
  }

  String? _formatDate(DateTime? date) {
    if (date == null) return null;
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  Future<void> _saveNameEdit() async {
    if (!Globals.checkInternetWithToast()) return;
    if (!_isEditingName) return;
    final newName = _nameController.text.trim();
    if (newName.isEmpty) {
      ToastService.show('Name cannot be empty', type: ToastType.error);
      return;
    }
    setState(() => _isEditingName = false);
    if (newName != _latestName) {
      LocalToCloud.syncData(
        ops: [
          SyncOp(
            tableName: 'users',
            type: SyncType.update,
            data: {'id': widget.user.id, 'name': newName},
            description: 'Updated name for ${widget.user.name} to $newName',
          ),
        ],
        onPop: () => ToastService.show('Name updated successfully'),
      );
    }
  }

  Future<void> _pickAndUploadImage(String userId) async {
    if (_isUploadingImage) return;
    if (!Globals.checkInternetWithToast()) return;
    try {
      final cropped = await pickAndCropImage(
        context,
        preset: ImageCropPreset.profilePhoto,
      );
      if (cropped == null || !mounted) return;

      setState(() => _isUploadingImage = true);

      final fileName =
          'user_image_${userId}_${DateTime.now().millisecondsSinceEpoch}.${cropped.extension}';
      final storagePath = 'userImage/$fileName';

      await LocalToCloud.syncData(
        context: context,
        popOnSuccess: false,
        ops: [
          SyncOp(
            tableName: 'users',
            type: SyncType.update,
            deleteOldFile: true,
            data: {'id': userId},
            description: 'Updated profile image for ${widget.user.name}',
            files: [
              FileUploadInfo(
                fieldName: 'user_image',
                storagePath: storagePath,
                file: cropped.bytes,
                fileExtension: cropped.extension,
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
      if (mounted) {
        ToastService.show('Failed to update image', type: ToastType.error);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isUploadingImage = false;
        });
      }
    }
  }

  Stream<List<Permission>> _fetchPermissions(
    String? employeeId,
    String? designationId,
  ) {
    if (designationId == null || designationId.isEmpty) {
      return Stream.value([]);
    }
    final db = AppDatabase.instance;
    final query = db.select(db.permissions)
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

  void _showEditPersonalDialog(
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
        if (mounted) setState(() {});
      },
    );
  }

  void _showEditAddressDialog(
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
        if (mounted) setState(() {});
      },
    );
  }

  void _showEditEmergencyContactDialog(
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
        if (mounted) setState(() {});
      },
    );
  }

  void _showEditIdentityDocumentsDialog(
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
        if (mounted) setState(() {});
      },
    );
  }

  void _showEditAadharDocumentsDialog(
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
        if (mounted) setState(() {});
      },
    );
  }

  void _showEditEmploymentDialog(
    AppUser user,
    ColorScheme colorScheme,
    TextTheme textTheme,
  ) {
    EditUserDetails.show(
      context: context,
      user: user,
      colorScheme: colorScheme,
      textTheme: textTheme,
      mode: EditUserDetailsMode.employment,
      designations: widget.designations,
      allUsers: widget.allUsers,
      onSave: () {
        if (mounted) setState(() {});
      },
    );
  }

  void _showCreateUserDialog(
    AppUser user,
    ColorScheme colorScheme,
    String? initialEmail,
  ) {
    CreateUserDialog.show(
      context: context,
      selectedEmp: user,
      colorScheme: colorScheme,
      initialEmail: initialEmail,
      onUserCreated: () {
        if (mounted) setState(() {});
      },
    );
  }

  void _showUpdateEmailDialog(
    AppUser user,
    ColorScheme colorScheme,
    String? initialEmail,
  ) {
    UpdateUserEmailDialog.show(
      context: context,
      selectedEmp: user,
      colorScheme: colorScheme,
      initialEmail: initialEmail,
      onEmailUpdated: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.9,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scrollController) => Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          children: [
            // Drag handle
            Container(
              margin: const EdgeInsets.symmetric(vertical: 12),
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(
                  context,
                ).colorScheme.outline.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Expanded(
              child: StreamBuilder<AppUser>(
                stream: _userStream,
                initialData: widget.user,
                builder: (context, snapshot) {
                  final user = snapshot.data ?? widget.user;
                  _latestName = user.name;
                  return GestureDetector(
                    onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                    behavior: HitTestBehavior.opaque,
                    child: SingleChildScrollView(
                      controller: scrollController,
                      padding: const EdgeInsets.all(20),
                      child: _buildContent(context, user),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context, AppUser user) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    Widget detailRow(String label, String? value, {IconData? icon}) {
      final trimmedValue = value?.trim();
      if (trimmedValue == null || trimmedValue.isEmpty) {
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
                  'Not specified',
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            ],
          ),
        );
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
                trimmedValue,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final designationName = widget.designations
        .where((d) => d.id == user.designationId)
        .firstOrNull
        ?.designationName;
    final assignedToNames = [
      for (final id in user.managerIdList)
        ?widget.allUsers.where((u) => u.id == id).firstOrNull?.name,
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
        // ── Avatar + Name header ──────────────────────────────────────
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
                        user.userImage != null && user.userImage!.isNotEmpty
                        ? storageImageProvider(user.userImage!)
                        : null,
                    child: user.userImage == null || user.userImage!.isEmpty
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
                              : () => _pickAndUploadImage(user.id),
                          style: IconButton.styleFrom(
                            minimumSize: Size.zero,
                            padding: const EdgeInsets.all(6),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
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
                          constraints: const BoxConstraints(),
                          tooltip: 'Change Image',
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
                    // Name with inline edit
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
                              Expanded(
                                child: Text(
                                  user.name ?? 'No Name',
                                  style: textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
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
                    // Email + verified/terminated badge
                    if (user.email != null)
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              user.email!,
                              style: textTheme.titleSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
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
                            )
                          else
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
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // ── User Settings Card ────────────────────────────────────────
        SectionCard(
          title: 'User Settings',
          icon: Icons.manage_accounts_outlined,
          children: [
            if (user.isUser == true) ...[
              if (user.terminated == false) LoginStatusTag(userId: user.userId),
              if (user.terminated == false) PausedTag(memberId: user.id),
              if (user.terminated == false)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 12,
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
                                    await supa
                                        .Supabase
                                        .instance
                                        .client
                                        .functions
                                        .invoke(
                                          'deleteUser',
                                          body: {'id': user.userId},
                                        );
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
                                                'Terminated user access for ${user.name}',
                                          ),
                                        ],
                                        popOnSuccess: false,
                                      );
                                    }

                                    // Generate and settle the pending payroll
                                    // when the admin chose to.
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
                                      setState(() => _isTerminating = false);
                                    }
                                  }
                                }
                              },
                      ),
                      PauseUserButton(user: user),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.email_outlined, size: 16),
                        label: const Text('Change Email'),
                        onPressed: () => _showUpdateEmailDialog(
                          user,
                          colorScheme,
                          user.email,
                        ),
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
                      onDeleted: () => Navigator.of(context).pop(),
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
                    onPressed: () =>
                        _showCreateUserDialog(user, colorScheme, user.email),
                  ),
                ),
              if (canDeleteEmployee(user))
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: DeleteEmployeeButton(
                      employee: user,
                      onDeleted: () => Navigator.of(context).pop(),
                    ),
                  ),
                ),
            ],
          ],
        ),

        // ── Personal Information ──────────────────────────────────────
        SectionCard(
          title: 'Personal Information',
          icon: Icons.person_outline,
          onEdit: user.terminated == true
              ? null
              : () => _showEditPersonalDialog(user, colorScheme, textTheme),
          children: [
            detailRow('Employee ID', user.employeeId),
            detailRow('Phone', user.phoneNumber),
            detailRow('Gender', user.gender),
            detailRow('Date of Birth', _formatDate(user.dob)),
          ],
        ),

        // ── Employment Details ────────────────────────────────────────
        SectionCard(
          title: 'Employment Details',
          icon: Icons.work_outline,
          onEdit: user.terminated == true
              ? null
              : () => _showEditEmploymentDialog(user, colorScheme, textTheme),
          children: [
            detailRow('Joining Date', _formatDate(user.joiningDate)),
            detailRow('Designation', designationName),
            detailRow('Assigned To', assignedToName),
          ],
        ),

        // ── Address Details ───────────────────────────────────────────
        SectionCard(
          title: 'Address Details',
          icon: Icons.location_on_outlined,
          onEdit: user.terminated == true
              ? null
              : () => _showEditAddressDialog(user, colorScheme, textTheme),
          children: [
            detailRow('Landmark', user.landmark),
            detailRow('City', user.city),
            detailRow('State', user.state),
            detailRow('Pincode', user.pincode),
          ],
        ),

        // ── Identity Documents ────────────────────────────────────────
        SectionCard(
          title: 'Identity Documents',
          icon: Icons.badge_outlined,
          children: [
            UserDetailsDocumentRow(
              label: 'Enrolment No.',
              value: user.enrolementNumber,
              filePath: user.enrolementFilePath,
              colorScheme: colorScheme,
              textTheme: textTheme,
              employeeName: user.name,
              terminated: user.terminated == true,
              onEdit: user.terminated == true
                  ? null
                  : () => _showEditIdentityDocumentsDialog(
                      user,
                      colorScheme,
                      textTheme,
                    ),
            ),
            UserDetailsDocumentRow(
              label: 'Aadhar No.',
              value: user.adharNumber,
              filePath: user.adharFilePath,
              colorScheme: colorScheme,
              textTheme: textTheme,
              employeeName: user.name,
              terminated: user.terminated == true,
              onEdit: user.terminated == true
                  ? null
                  : () => _showEditAadharDocumentsDialog(
                      user,
                      colorScheme,
                      textTheme,
                    ),
            ),
          ],
        ),

        // ── Emergency Contact ─────────────────────────────────────────
        if (user.isUser == true && hasEmergencyContact)
          SectionCard(
            title: 'Emergency Contact',
            icon: Icons.emergency_outlined,
            onEdit: user.terminated == true
                ? null
                : () => _showEditEmergencyContactDialog(
                    user,
                    colorScheme,
                    textTheme,
                  ),
            children: [
              detailRow('Emergency Phone', user.emargencyPhoneNumber),
              detailRow('Relation', user.emargencyRelation),
            ],
          ),

        // ── Employment Status (if terminated) ─────────────────────────
        if (user.terminated)
          SectionCard(
            title: 'Employment Status',
            icon: Icons.work_off_outlined,
            children: [
              detailRow('Terminated On', _formatDate(user.terminatedAt)),
            ],
          ),

        // ── Permissions ───────────────────────────────────────────────
        if (user.isUser == true)
          SectionCard(
            title: 'Permissions',
            icon: Icons.admin_panel_settings_outlined,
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
    );
  }
}
