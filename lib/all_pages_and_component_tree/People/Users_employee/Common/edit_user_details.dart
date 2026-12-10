import 'dart:io';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/supabase_storage_service.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/multiselect_dropdown.dart';
import '../../../../Global/Components/employee_option_row.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import 'package:avdok/services/hierarchy.dart';

enum EditUserDetailsMode {
  personal,
  employment,
  address,
  emergencyContact,
  identityDocuments,
  aadharDocuments,
}

class EditUserDetails {
  static String? _formatDate(DateTime? date) {
    if (date == null) return null;
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  static Widget _buildFilePickerWidget({
    required String title,
    required String? fileName,
    required VoidCallback onTap,
    VoidCallback? onRemove,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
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
            style: textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
        ),
        const SizedBox(height: 6),
        StatefulBuilder(
          builder: (context, setHoverState) {
            return MouseRegion(
              cursor: isLoading
                  ? SystemMouseCursors.basic
                  : SystemMouseCursors.click,
              onEnter: (_) =>
                  !isLoading ? setHoverState(() => isHovered = true) : null,
              onExit: (_) =>
                  !isLoading ? setHoverState(() => isHovered = false) : null,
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
                          Icons.insert_drive_file_rounded,
                          size: 16,
                          color: colorScheme.onSurface.withValues(alpha: 0.6),
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          fileName ?? 'Tap to select file',
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: fileName != null
                                ? colorScheme.onSurface
                                : colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      ),
                      if (fileName != null && !isLoading) ...[
                        const SizedBox(width: 8),
                        if (onRemove != null)
                          IconButton(
                            onPressed: onRemove,
                            icon: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: colorScheme.error,
                            ),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            visualDensity: VisualDensity.compact,
                          )
                        else
                          Icon(
                            Icons.check_circle_rounded,
                            size: 16,
                            color: colorScheme.tertiary,
                          ),
                      ],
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

  static void show({
    required BuildContext context,
    required AppUser user,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required EditUserDetailsMode mode,
    List<DesignationData>? designations,
    List<AppUser>? allUsers,
    List<String>? states,
    required VoidCallback onSave,
  }) {
    // Controllers for Personal Info
    final phoneController = TextEditingController(text: user.phoneNumber);
    final dobController = TextEditingController(text: _formatDate(user.dob));
    String? selectedGender = user.gender;

    // Controllers for Employment Details
    String? selectedDesignationId = user.designationId;
    final joiningDateController = TextEditingController(
      text: _formatDate(user.joiningDate),
    );
    // Reporting lines. Employees this one reports to, and employees that
    // report to this one (saving re-wires them, see computeChildChanges).
    final firmUsers = (allUsers ?? const <AppUser>[])
        .where((u) => !u.rowDeleted)
        .toList();
    final userGraph = ParentGraph.ofUsers(firmUsers);
    final knownUserIds = {for (final u in firmUsers) u.id};
    final initialManagers = user.managerIdList.toSet();
    // Managers whose row no longer exists are dropped from the picker.
    List<String> selectedManagers = user.managerIdList
        .where(knownUserIds.contains)
        .toList();
    final initialReports = userGraph.childrenOf(user.id).toSet();
    Set<String> selectedReports = {...initialReports};
    String userName(String id) {
      final u = firmUsers.where((e) => e.id == id).firstOrNull;
      return u?.name ?? u?.email ?? 'Unknown';
    }

    // Picker rows: photo, name and designation tag.
    final designationNames = {
      for (final d in designations ?? const <DesignationData>[])
        d.id: d.designationName ?? '',
    };
    Widget employeeOption(AppUser u, {String? subtitle}) => EmployeeOptionRow(
      name: u.name ?? u.email ?? 'No Name',
      imageUrl: u.userImage,
      designation: designationNames[u.designationId],
      subtitle: subtitle,
    );
    Widget employeeChipAvatar(String id) {
      final u = firmUsers.where((e) => e.id == id).firstOrNull;
      return EmployeeAvatar(name: userName(id), imageUrl: u?.userImage);
    }

    bool sameSet(Set<String> a, Set<String> b) =>
        a.length == b.length && a.containsAll(b);

    // Controllers for Address Details
    final landmarkController = TextEditingController(text: user.landmark);
    final cityController = TextEditingController(text: user.city);
    String? selectedState = user.state;
    final pincodeController = TextEditingController(text: user.pincode);

    final emergencyPhoneController = TextEditingController(
      text: user.emargencyPhoneNumber,
    );
    String? selectedRelation = user.emargencyRelation;

    bool isSaving = false;
    bool enrolementFileRemoved = false;
    bool adharFileRemoved = false;

    // Controllers for Identity Documents
    final enrolmentNumberController = TextEditingController(
      text: user.enrolementNumber,
    );
    String? enrolementFileName;
    String? enrolementFilePath;
    Uint8List? enrolementFileBytes;
    bool isPickingEnrolement = false;

    // Controllers for Aadhar Documents
    final adharNumberController = TextEditingController(text: user.adharNumber);
    String? adharFileName;
    String? adharFilePath;
    Uint8List? adharFileBytes;
    bool isPickingAdhar = false;

    bool checkHasChanges() {
      if (mode == EditUserDetailsMode.personal) {
        DateTime? dob;
        if (dobController.text.isNotEmpty) {
          final parts = dobController.text.split('/');
          if (parts.length == 3) {
            dob = DateTime(
              int.parse(parts[2]),
              int.parse(parts[1]),
              int.parse(parts[0]),
            );
          }
        }
        return phoneController.text.trim() != (user.phoneNumber ?? '') ||
            selectedGender != user.gender ||
            (dob != null &&
                (user.dob == null || !DateUtils.isSameDay(dob, user.dob!))) ||
            (dob == null && user.dob != null);
      } else if (mode == EditUserDetailsMode.employment) {
        DateTime? joiningDate;
        if (joiningDateController.text.isNotEmpty) {
          final parts = joiningDateController.text.split('/');
          if (parts.length == 3) {
            joiningDate = DateTime(
              int.parse(parts[2]),
              int.parse(parts[1]),
              int.parse(parts[0]),
            );
          }
        }
        return selectedDesignationId != user.designationId ||
            (joiningDate != null &&
                (user.joiningDate == null ||
                    !DateUtils.isSameDay(joiningDate, user.joiningDate!))) ||
            (joiningDate == null && user.joiningDate != null) ||
            !sameSet(selectedManagers.toSet(), initialManagers) ||
            !sameSet(selectedReports, initialReports);
      } else if (mode == EditUserDetailsMode.address) {
        return landmarkController.text.trim() != (user.landmark ?? '') ||
            cityController.text.trim() != (user.city ?? '') ||
            selectedState != user.state ||
            pincodeController.text.trim() != (user.pincode ?? '');
      } else if (mode == EditUserDetailsMode.emergencyContact) {
        return emergencyPhoneController.text.trim() !=
                (user.emargencyPhoneNumber ?? '') ||
            selectedRelation != user.emargencyRelation;
      } else if (mode == EditUserDetailsMode.identityDocuments) {
        return enrolmentNumberController.text.trim() !=
                (user.enrolementNumber ?? '') ||
            enrolementFileName != null ||
            enrolementFileRemoved;
      } else if (mode == EditUserDetailsMode.aadharDocuments) {
        return adharNumberController.text.trim() != (user.adharNumber ?? '') ||
            adharFileName != null ||
            adharFileRemoved;
      }
      return false;
    }

    void handleClose(BuildContext dialogContext) {
      if (!checkHasChanges()) {
        Navigator.of(dialogContext).pop();
        return;
      }

      ConfirmationDialog.show(
        context: dialogContext,
        title: 'Discard Changes?',
        message:
            'Are you sure you want to discard your changes? All edits will be lost.',
        confirmText: 'Discard',
        cancelText: 'Keep Editing',
        isDestructive: true,
        icon: Icons.delete_outline_rounded,
        onConfirm: () => Navigator.of(dialogContext).pop(),
      );
    }

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final isPersonal = mode == EditUserDetailsMode.personal;
            final isEmployment = mode == EditUserDetailsMode.employment;
            final isAddress = mode == EditUserDetailsMode.address;
            final isEmergencyContact =
                mode == EditUserDetailsMode.emergencyContact;
            final isIdentityDocuments =
                mode == EditUserDetailsMode.identityDocuments;
            final isAadharDocuments =
                mode == EditUserDetailsMode.aadharDocuments;

            String title = 'Edit Details';
            IconData headerIcon = Icons.edit_note_outlined;

            if (isPersonal) {
              title = 'Edit Personal Information';
              headerIcon = Icons.person_outline;
            } else if (isEmployment) {
              title = 'Edit Employment Details';
              headerIcon = Icons.work_outline;
            } else if (isAddress) {
              title = 'Edit Address Details';
              headerIcon = Icons.location_on_outlined;
            } else if (isEmergencyContact) {
              title = 'Edit Emergency Contact';
              headerIcon = Icons.emergency_outlined;
            } else if (isIdentityDocuments) {
              title = 'Edit Enrolment Document';
              headerIcon = Icons.badge_outlined;
            } else if (isAadharDocuments) {
              title = 'Edit Aadhar Document';
              headerIcon = Icons.credit_card_rounded;
            }

            Future<void> pickEnrolementFile() async {
              setDialogState(() => isPickingEnrolement = true);
              try {
                final result = await FilePicker.pickFiles(
                  type: FileType.custom,
                  allowedExtensions: ['pdf'],
                  allowMultiple: false,
                  withData: kIsWeb,
                );
                if (result == null || result.files.isEmpty) return;

                final selectedFile = result.files.first;
                if (kIsWeb && selectedFile.bytes == null) {
                  ToastService.show(
                    'Could not read the selected PDF. Please try again.',
                    type: ToastType.error,
                  );
                  return;
                }
                if (!kIsWeb && selectedFile.path == null) {
                  ToastService.show(
                    'Could not access the selected PDF. Please try again.',
                    type: ToastType.error,
                  );
                  return;
                }

                if (!context.mounted) return;
                setDialogState(() {
                  enrolementFileName = selectedFile.name;
                  enrolementFilePath = selectedFile.path;
                  enrolementFileBytes = selectedFile.bytes;
                  enrolementFileRemoved = false;
                });
              } finally {
                if (context.mounted) {
                  setDialogState(() => isPickingEnrolement = false);
                }
              }
            }

            Future<void> pickAdharFile() async {
              setDialogState(() => isPickingAdhar = true);
              try {
                final result = await FilePicker.pickFiles(
                  type: FileType.custom,
                  allowedExtensions: ['pdf'],
                  allowMultiple: false,
                  withData: kIsWeb,
                );
                if (result == null || result.files.isEmpty) return;

                final selectedFile = result.files.first;
                if (kIsWeb && selectedFile.bytes == null) {
                  ToastService.show(
                    'Could not read the selected PDF. Please try again.',
                    type: ToastType.error,
                  );
                  return;
                }
                if (!kIsWeb && selectedFile.path == null) {
                  ToastService.show(
                    'Could not access the selected PDF. Please try again.',
                    type: ToastType.error,
                  );
                  return;
                }

                if (!context.mounted) return;
                setDialogState(() {
                  adharFileName = selectedFile.name;
                  adharFilePath = selectedFile.path;
                  adharFileBytes = selectedFile.bytes;
                  adharFileRemoved = false;
                });
              } finally {
                if (context.mounted) {
                  setDialogState(() => isPickingAdhar = false);
                }
              }
            }

            return PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, result) {
                if (didPop) return;
                handleClose(context);
              },
              child: Dialog(
                backgroundColor: Colors.transparent,
                elevation: 0,
                insetPadding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  width: MediaQuery.of(context).size.width > 600
                      ? 500
                      : MediaQuery.of(context).size.width,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: colorScheme.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: colorScheme.outline.withValues(alpha: 0.8),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.1),
                        blurRadius: 20,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: colorScheme.tertiary.withValues(
                                alpha: 0.1,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              headerIcon,
                              color: colorScheme.tertiary,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            title,
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),

                      // Content
                      Flexible(
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (isPersonal) ...[
                                CustomTextField(
                                  controller: TextEditingController(
                                    text: user.employeeId,
                                  ),
                                  hintText: 'Employee ID',
                                  title: 'Employee ID',
                                  readOnly: true,
                                ),
                                const SizedBox(height: 14),
                                CustomTextField(
                                  controller: phoneController,
                                  hintText: 'Phone',
                                  title: 'Phone',
                                  isPhone: true,
                                  isRequired: true,
                                  onChanged: (val) => setDialogState(() {}),
                                ),
                                const SizedBox(height: 14),
                                CustomDropdown<String>(
                                  value: selectedGender,
                                  title: 'Gender',
                                  hintText: 'Select Gender',
                                  items: const [
                                    DropdownMenuItem(
                                      value: 'Male',
                                      child: Text('Male'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'Female',
                                      child: Text('Female'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'Other',
                                      child: Text('Other'),
                                    ),
                                  ],
                                  onChanged: (val) {
                                    setDialogState(() => selectedGender = val);
                                  },
                                  isRequired: true,
                                ),
                                const SizedBox(height: 14),
                                CustomTextField(
                                  controller: dobController,
                                  hintText: 'DD/MM/YYYY',
                                  title: 'Date of Birth',
                                  readOnly: true,
                                  showTrailingIcon: true,
                                  trailingIcon: Icons.calendar_month_rounded,
                                  onTap: () async {
                                    final DateTime? picked =
                                        await showDatePicker(
                                          context: context,
                                          initialDate:
                                              user.dob ?? DateTime(2000),
                                          firstDate: DateTime(1900),
                                          lastDate: DateTime.now(),
                                          builder: (context, child) {
                                            return Theme(
                                              data: Theme.of(context).copyWith(
                                                colorScheme: colorScheme,
                                              ),
                                              child: child!,
                                            );
                                          },
                                        );
                                    if (picked != null) {
                                      setDialogState(() {
                                        dobController.text =
                                            '${picked.day.toString().padLeft(2, '0')}/${picked.month.toString().padLeft(2, '0')}/${picked.year}';
                                      });
                                    }
                                  },
                                ),
                              ] else if (isEmployment) ...[
                                // Employment Details
                                CustomDropdown<String>(
                                  value: selectedDesignationId,
                                  title: 'Designation',
                                  hintText: 'Select Designation',
                                  items: (designations ?? []).map((d) {
                                    return DropdownMenuItem(
                                      value: d.id,
                                      child: Text(
                                        d.designationName ?? 'No Name',
                                      ),
                                    );
                                  }).toList(),
                                  onChanged: (val) {
                                    setDialogState(
                                      () => selectedDesignationId = val,
                                    );
                                  },
                                  isRequired: true,
                                ),
                                const SizedBox(height: 14),
                                CustomTextField(
                                  controller: joiningDateController,
                                  hintText: 'DD/MM/YYYY',
                                  title: 'Joining Date',
                                  readOnly: true,
                                  showTrailingIcon: true,
                                  trailingIcon: Icons.calendar_month_rounded,
                                  onTap: () async {
                                    final DateTime? picked =
                                        await showDatePicker(
                                          context: context,
                                          initialDate:
                                              user.joiningDate ??
                                              DateTime.now(),
                                          firstDate: DateTime(1900),
                                          lastDate: DateTime.now().add(
                                            const Duration(days: 365),
                                          ),
                                          builder: (context, child) {
                                            return Theme(
                                              data: Theme.of(context).copyWith(
                                                colorScheme: colorScheme,
                                              ),
                                              child: child!,
                                            );
                                          },
                                        );
                                    if (picked != null) {
                                      setDialogState(() {
                                        joiningDateController.text =
                                            '${picked.day.toString().padLeft(2, '0')}/${picked.month.toString().padLeft(2, '0')}/${picked.year}';
                                      });
                                    }
                                  },
                                ),
                                const SizedBox(height: 14),
                                Builder(
                                  builder: (context) {
                                    // Not itself, nobody below it and nobody
                                    // below a person ticked as reporting to it.
                                    final blocked = <String>{
                                      user.id,
                                      ...userGraph.descendantsOf(user.id),
                                      for (final r in selectedReports) ...{
                                        r,
                                        ...userGraph.descendantsOf(r),
                                      },
                                    };
                                    return MultiSelectDropdown<String>(
                                      selectedValues: selectedManagers,
                                      title: 'Reports To',
                                      hintText: 'Select one or more employees',
                                      validate: false,
                                      showSearch: true,
                                      searchHintText: 'Search employees...',
                                      displayStringForOption: userName,
                                      chipAvatarBuilder: employeeChipAvatar,
                                      items: [
                                        for (final u in firmUsers)
                                          if (!blocked.contains(u.id) &&
                                              !u.terminated)
                                            DropdownMenuItem(
                                              value: u.id,
                                              child: employeeOption(u),
                                            ),
                                      ],
                                      onChanged: (values) {
                                        setDialogState(() {
                                          selectedManagers = values;
                                          selectedReports.removeAll(
                                            userGraph.ancestorsOfAll(values),
                                          );
                                        });
                                      },
                                    );
                                  },
                                ),
                                const SizedBox(height: 14),
                                Builder(
                                  builder: (context) {
                                    final above = userGraph.ancestorsOfAll(
                                      selectedManagers,
                                    );
                                    return MultiSelectDropdown<String>(
                                      selectedValues: selectedReports.toList(),
                                      title: 'Who Reports To This Employee',
                                      hintText: 'Optional: select employees',
                                      validate: false,
                                      showSearch: true,
                                      searchHintText: 'Search employees...',
                                      displayStringForOption: userName,
                                      chipAvatarBuilder: employeeChipAvatar,
                                      items: [
                                        for (final u in firmUsers)
                                          if (u.id != user.id &&
                                              !above.contains(u.id) &&
                                              u.admin != true &&
                                              u.adminAdvocate != true &&
                                              (!u.terminated ||
                                                  initialReports.contains(
                                                    u.id,
                                                  )))
                                            DropdownMenuItem(
                                              value: u.id,
                                              child: employeeOption(
                                                u,
                                                subtitle: reportsToLine(
                                                  u.managerIdList.map(
                                                    (m) => firmUsers
                                                        .where((e) => e.id == m)
                                                        .firstOrNull
                                                        ?.name,
                                                  ),
                                                ),
                                              ),
                                            ),
                                      ],
                                      onChanged: (values) {
                                        setDialogState(
                                          () =>
                                              selectedReports = values.toSet(),
                                        );
                                      },
                                    );
                                  },
                                ),
                              ] else if (isAddress) ...[
                                CustomTextField(
                                  controller: landmarkController,
                                  hintText: 'Landmark',
                                  title: 'Landmark',
                                  isRequired: true,
                                  onChanged: (val) => setDialogState(() {}),
                                ),
                                const SizedBox(height: 14),
                                CustomTextField(
                                  controller: cityController,
                                  hintText: 'City',
                                  title: 'City',
                                  isRequired: true,
                                  onChanged: (val) => setDialogState(() {}),
                                ),
                                const SizedBox(height: 14),
                                CustomDropdown<String>(
                                  value: selectedState,
                                  title: 'State',
                                  hintText: 'Select State',
                                  showSearch: true,
                                  searchHintText: 'Search state...',
                                  items: (states ?? []).map((s) {
                                    return DropdownMenuItem(
                                      value: s,
                                      child: Text(s),
                                    );
                                  }).toList(),
                                  onChanged: (val) {
                                    setDialogState(() => selectedState = val);
                                  },
                                  isRequired: true,
                                ),
                                const SizedBox(height: 14),
                                CustomTextField(
                                  controller: pincodeController,
                                  hintText: 'Pincode',
                                  title: 'Pincode',
                                  isRequired: true,
                                  isOnlyNumber: true,
                                  minLength: 6,
                                  maxLength: 6,
                                  onChanged: (val) => setDialogState(() {}),
                                ),
                              ],

                              if (isEmergencyContact) ...[
                                CustomTextField(
                                  controller: emergencyPhoneController,
                                  hintText: 'Emergency Phone Number',
                                  title: 'Emergency Phone Number',
                                  isRequired: true,
                                  isOnlyNumber: true,
                                  maxLength: 10,
                                  onChanged: (val) => setDialogState(() {}),
                                ),
                                const SizedBox(height: 16),
                                CustomDropdown<String>(
                                  value: selectedRelation,
                                  title: 'Relation',
                                  hintText: 'Select Relation',
                                  isRequired: true,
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
                                    setDialogState(() {
                                      selectedRelation = val;
                                    });
                                  },
                                ),
                              ],
                              if (isIdentityDocuments) ...[
                                CustomTextField(
                                  controller: enrolmentNumberController,
                                  hintText: 'Enter enrolment number',
                                  title: 'Enrolment No.',
                                  onChanged: (val) => setDialogState(() {}),
                                ),
                                const SizedBox(height: 14),
                                _buildFilePickerWidget(
                                  title: 'Enrolment File',
                                  fileName: enrolementFileRemoved
                                      ? null
                                      : (enrolementFileName ??
                                            (user.enrolementFilePath != null &&
                                                    user
                                                        .enrolementFilePath!
                                                        .isNotEmpty
                                                ? 'Current file'
                                                : null)),
                                  onTap: pickEnrolementFile,
                                  onRemove:
                                      (enrolementFileName != null ||
                                          (user.enrolementFilePath != null &&
                                              user
                                                  .enrolementFilePath!
                                                  .isNotEmpty))
                                      ? () {
                                          setDialogState(() {
                                            enrolementFileName = null;
                                            enrolementFilePath = null;
                                            enrolementFileBytes = null;
                                            enrolementFileRemoved = true;
                                          });
                                        }
                                      : null,
                                  colorScheme: colorScheme,
                                  textTheme: textTheme,
                                  isLoading: isPickingEnrolement,
                                ),
                              ],
                              if (isAadharDocuments) ...[
                                CustomTextField(
                                  controller: adharNumberController,
                                  hintText: 'Enter aadhar number',
                                  title: 'Aadhar No.',
                                  isOnlyNumber: true,
                                  minLength: 12,
                                  maxLength: 12,
                                  onChanged: (val) => setDialogState(() {}),
                                ),
                                const SizedBox(height: 14),
                                _buildFilePickerWidget(
                                  title: 'Aadhar File',
                                  fileName: adharFileRemoved
                                      ? null
                                      : (adharFileName ??
                                            (user.adharFilePath != null &&
                                                    user
                                                        .adharFilePath!
                                                        .isNotEmpty
                                                ? 'Current file'
                                                : null)),
                                  onTap: pickAdharFile,
                                  onRemove:
                                      (adharFileName != null ||
                                          (user.adharFilePath != null &&
                                              user.adharFilePath!.isNotEmpty))
                                      ? () {
                                          setDialogState(() {
                                            adharFileName = null;
                                            adharFilePath = null;
                                            adharFileBytes = null;
                                            adharFileRemoved = true;
                                          });
                                        }
                                      : null,
                                  colorScheme: colorScheme,
                                  textTheme: textTheme,
                                  isLoading: isPickingAdhar,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 32),

                      // Footer
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: isSaving
                                ? null
                                : () => handleClose(context),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 16,
                              ),
                            ),
                            child: Text(
                              'Cancel',
                              style: textTheme.labelLarge?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          ElevatedButton(
                            onPressed:
                                isSaving ||
                                    isPickingEnrolement ||
                                    isPickingAdhar ||
                                    (isAddress &&
                                        (pincodeController.text.length != 6)) ||
                                    (isEmergencyContact &&
                                        (emergencyPhoneController.text.length !=
                                            10))
                                ? null
                                : () async {
                                    if (!checkHasChanges()) {
                                      Navigator.pop(context);
                                      return;
                                    }

                                    if (!Globals.checkInternetWithToast()) {
                                      return;
                                    }

                                    setDialogState(() => isSaving = true);
                                    try {
                                      final Map<String, dynamic> data = {
                                        'id': user.id,
                                      };

                                      if (isPersonal) {
                                        DateTime? dob;
                                        if (dobController.text.isNotEmpty) {
                                          final parts = dobController.text
                                              .split('/');
                                          if (parts.length == 3) {
                                            dob = DateTime(
                                              int.parse(parts[2]),
                                              int.parse(parts[1]),
                                              int.parse(parts[0]),
                                            );
                                          }
                                        }
                                        data.addAll({
                                          'phone_number': phoneController.text
                                              .trim(),
                                          'gender': selectedGender,
                                          'dob': dob?.toIso8601String(),
                                        });
                                      } else if (isEmployment) {
                                        DateTime? joiningDate;
                                        if (joiningDateController
                                            .text
                                            .isNotEmpty) {
                                          final parts = joiningDateController
                                              .text
                                              .split('/');
                                          if (parts.length == 3) {
                                            joiningDate = DateTime(
                                              int.parse(parts[2]),
                                              int.parse(parts[1]),
                                              int.parse(parts[0]),
                                            );
                                          }
                                        }
                                        data.addAll({
                                          'designation_id':
                                              selectedDesignationId,
                                          'joining_date': joiningDate
                                              ?.toIso8601String(),
                                          'assigned_to': [
                                            ...selectedManagers,
                                            // Keep links to removed rows the
                                            // picker cannot show.
                                            ...initialManagers.where(
                                              (id) =>
                                                  !knownUserIds.contains(id),
                                            ),
                                          ],
                                        });
                                      } else if (isAddress) {
                                        data.addAll({
                                          'landmark': landmarkController.text
                                              .trim(),
                                          'city': cityController.text.trim(),
                                          'state': selectedState,
                                          'pincode': pincodeController.text
                                              .trim(),
                                        });
                                      } else if (isEmergencyContact) {
                                        data.addAll({
                                          'emargency_phone_number':
                                              emergencyPhoneController.text
                                                  .trim(),
                                          'emargency_relation':
                                              selectedRelation,
                                        });
                                      } else if (isIdentityDocuments) {
                                        data.addAll({
                                          'enrolement_number':
                                              enrolmentNumberController.text
                                                  .trim(),
                                          'has_enrolement_no':
                                              enrolmentNumberController.text
                                                  .trim()
                                                  .isNotEmpty,
                                        });
                                        if (enrolementFileRemoved) {
                                          data['enrolement_file_path'] = null;
                                        }
                                      } else if (isAadharDocuments) {
                                        data.addAll({
                                          'adhar_number': adharNumberController
                                              .text
                                              .trim(),
                                        });
                                        if (adharFileRemoved) {
                                          data['adhar_file_path'] = null;
                                        }
                                      }

                                      // Delete old file from storage if a new one is being uploaded
                                      if (isIdentityDocuments &&
                                          enrolementFileBytes != null &&
                                          user.enrolementFilePath != null &&
                                          user.enrolementFilePath!.isNotEmpty) {
                                        try {
                                          await SupabaseStorageService.deleteFileByUrl(
                                            fileUrl: user.enrolementFilePath!,
                                          );
                                          debugPrint(
                                            'EditUser: ✓ Deleted old enrolement file',
                                          );
                                        } catch (e) {
                                          debugPrint(
                                            'EditUser: Failed to delete old enrolement file: $e',
                                          );
                                        }
                                      }
                                      if (isAadharDocuments &&
                                          adharFileBytes != null &&
                                          user.adharFilePath != null &&
                                          user.adharFilePath!.isNotEmpty) {
                                        try {
                                          await SupabaseStorageService.deleteFileByUrl(
                                            fileUrl: user.adharFilePath!,
                                          );
                                          debugPrint(
                                            'EditUser: ✓ Deleted old adhar file',
                                          );
                                        } catch (e) {
                                          debugPrint(
                                            'EditUser: Failed to delete old adhar file: $e',
                                          );
                                        }
                                      }

                                      List<FileUploadInfo>? files;
                                      if (isIdentityDocuments) {
                                        final uploadFiles = <FileUploadInfo>[];
                                        if (kIsWeb) {
                                          if (enrolementFileBytes != null) {
                                            uploadFiles.add(
                                              FileUploadInfo(
                                                fieldName:
                                                    'enrolement_file_path',
                                                storagePath:
                                                    'enrolementFile/${user.id}_${DateTime.now().millisecondsSinceEpoch}.pdf',
                                                file: enrolementFileBytes,
                                                fileExtension: 'pdf',
                                              ),
                                            );
                                          }
                                        } else {
                                          if (enrolementFilePath != null) {
                                            uploadFiles.add(
                                              FileUploadInfo(
                                                fieldName:
                                                    'enrolement_file_path',
                                                storagePath:
                                                    'enrolementFile/${user.id}_${DateTime.now().millisecondsSinceEpoch}${p.extension(enrolementFilePath!)}',
                                                file: File(enrolementFilePath!),
                                                fileExtension: p
                                                    .extension(
                                                      enrolementFilePath!,
                                                    )
                                                    .replaceFirst('.', ''),
                                              ),
                                            );
                                          }
                                        }
                                        if (uploadFiles.isNotEmpty) {
                                          files = uploadFiles;
                                        }
                                      } else if (isAadharDocuments) {
                                        final uploadFiles = <FileUploadInfo>[];
                                        if (kIsWeb) {
                                          if (adharFileBytes != null) {
                                            uploadFiles.add(
                                              FileUploadInfo(
                                                fieldName: 'adhar_file_path',
                                                storagePath:
                                                    'adharFile/${user.id}_${DateTime.now().millisecondsSinceEpoch}.pdf',
                                                file: adharFileBytes,
                                                fileExtension: 'pdf',
                                              ),
                                            );
                                          }
                                        } else {
                                          if (adharFilePath != null) {
                                            uploadFiles.add(
                                              FileUploadInfo(
                                                fieldName: 'adhar_file_path',
                                                storagePath:
                                                    'adharFile/${user.id}_${DateTime.now().millisecondsSinceEpoch}${p.extension(adharFilePath!)}',
                                                file: File(adharFilePath!),
                                                fileExtension: p
                                                    .extension(adharFilePath!)
                                                    .replaceFirst('.', ''),
                                              ),
                                            );
                                          }
                                        }
                                        if (uploadFiles.isNotEmpty) {
                                          files = uploadFiles;
                                        }
                                      }

                                      final reportChanges = isEmployment
                                          ? computeChildChanges(
                                              nodeId: user.id,
                                              newParents: selectedManagers,
                                              oldChildren: initialReports,
                                              newChildren: selectedReports,
                                              graph: userGraph,
                                            )
                                          : const <ReparentChange>[];

                                      await LocalToCloud.syncData(
                                        ops: [
                                          for (final c in reportChanges)
                                            SyncOp(
                                              tableName: 'users',
                                              type: SyncType.update,
                                              data: {
                                                'id': c.id,
                                                'assigned_to': c.parents,
                                              },
                                              description:
                                                  'Reporting line of ${userName(c.id)} changed with ${user.name}',
                                            ),
                                          SyncOp(
                                            tableName: 'users',
                                            type: SyncType.update,
                                            data: data,
                                            files: files,
                                            description: isPersonal
                                                ? 'Updated personal info for ${user.name}'
                                                : isEmployment
                                                ? 'Updated employment details for ${user.name}'
                                                : isAddress
                                                ? 'Updated address details for ${user.name}'
                                                : isEmergencyContact
                                                ? 'Updated emergency contact for ${user.name}'
                                                : isAadharDocuments
                                                ? 'Updated Aadhar document for ${user.name}'
                                                : 'Updated enrolment document for ${user.name}',
                                            deleteOldFile:
                                                files != null ||
                                                (isIdentityDocuments &&
                                                    enrolementFileRemoved) ||
                                                (isAadharDocuments &&
                                                    adharFileRemoved),
                                            clearFiles: [
                                              if (isIdentityDocuments &&
                                                  enrolementFileRemoved)
                                                'enrolement_file_path',
                                              if (isAadharDocuments &&
                                                  adharFileRemoved)
                                                'adhar_file_path',
                                            ],
                                          ),
                                        ],
                                        onPop: () {
                                          Navigator.of(context).pop();
                                          onSave();
                                          ToastService.show(
                                            '${isPersonal
                                                ? "Personal information"
                                                : isEmployment
                                                ? "Employment details"
                                                : isAddress
                                                ? "Address details"
                                                : isEmergencyContact
                                                ? "Emergency contact"
                                                : isAadharDocuments
                                                ? "Aadhar document"
                                                : "Enrolment document"} updated successfully',
                                            type: ToastType.success,
                                          );
                                        },
                                      );
                                    } catch (e) {
                                      ToastService.show(
                                        'Failed to update: $e',
                                        type: ToastType.error,
                                      );
                                    } finally {
                                      if (context.mounted) {
                                        setDialogState(() => isSaving = false);
                                      }
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: colorScheme.primary,
                              foregroundColor: colorScheme.onPrimary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 32,
                                vertical: 16,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              elevation: 0,
                            ),
                            child: isSaving
                                ? SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: colorScheme.onPrimary,
                                    ),
                                  )
                                : const Text(
                                    'Save Changes',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
