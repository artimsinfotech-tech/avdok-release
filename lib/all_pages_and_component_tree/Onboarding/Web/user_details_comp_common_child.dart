import 'package:avdok/Global/layout/responsive_layout.dart';
import 'dart:async';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:avdok/Global/theme/app_text_styles.dart';
import 'package:flutter/foundation.dart';
import '../../../services/supabase_storage_service.dart';
import '../../../services/transient_retry.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../services/globals.dart';
import '../../../models/user_model.dart';
import '../../../all_pages_and_component_tree/Onboarding/Phone/firm_details_page.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/Components/image_crop/pick_and_crop_image.dart';
import '../../../Global/widgets/custom_dropdown.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../Global/widgets/file_viewer.dart' show storageImageProvider;

class UserDetailsCompCommonChild extends StatefulWidget {
  const UserDetailsCompCommonChild({
    super.key,
    this.hideHeading = false,
    this.prefill = false,
  });

  final bool hideHeading;
  final bool prefill;

  @override
  State<UserDetailsCompCommonChild> createState() =>
      _UserDetailsCompCommonChildState();
}

class _UserDetailsCompCommonChildState
    extends State<UserDetailsCompCommonChild> {
  final _formKey = GlobalKey<FormState>();

  String? _existingProfileImageUrl;
  String? _userType;
  Uint8List? _profileImageBytes;
  bool _imageCleared = false;
  bool _isPickingImage = false;
  final _enrollmentController = TextEditingController();
  final _fullNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _dobController = TextEditingController();

  final List<String> _userTypes = ['I am an advocate', 'I am not an advocate'];
  bool _isSaving = false;
  bool _hasChanges = false;

  // Initial values for change detection
  String _initialFullName = '';
  String _initialPhone = '';
  String _initialEnrollment = '';
  String _initialDob = '';
  String _initialUserType = '';

  @override
  void initState() {
    super.initState();
    if (widget.prefill) {
      _prefillFromGlobals();
    } else {
      _userType = _userTypes.first;
    }
    _saveInitialValues();
  }

  void _prefillFromGlobals() {
    final user = Globals.userDetails;
    if (user != null) {
      _fullNameController.text = user.name ?? '';
      _phoneController.text = user.phoneNumber ?? '';
      _enrollmentController.text = user.enrolementNumber ?? '';
      _existingProfileImageUrl = user.userImage;

      _userType = user.hasEnrolementNo
          ? 'I am an advocate'
          : 'I am not an advocate';

      if (user.dob != null) {
        final dob = user.dob!;
        _dobController.text =
            "${dob.day.toString().padLeft(2, '0')}/${dob.month.toString().padLeft(2, '0')}/${dob.year}";
      }
    } else {
      _userType = _userTypes.first;
    }
  }

  void _saveInitialValues() {
    _initialFullName = _fullNameController.text;
    _initialPhone = _phoneController.text;
    _initialEnrollment = _enrollmentController.text;
    _initialDob = _dobController.text;
    _initialUserType = _userType ?? '';
  }

  void _checkChanges() {
    if (!widget.prefill) return;
    final hasChanges =
        _fullNameController.text != _initialFullName ||
        _phoneController.text != _initialPhone ||
        _enrollmentController.text != _initialEnrollment ||
        _dobController.text != _initialDob ||
        (_userType ?? '') != _initialUserType ||
        _profileImageBytes != null ||
        _imageCleared;
    if (hasChanges != _hasChanges) {
      setState(() => _hasChanges = hasChanges);
    }
  }

  void _clearImage() {
    setState(() {
      _profileImageBytes = null;
      _existingProfileImageUrl = null;
      _imageCleared = true;
    });
    _checkChanges();
  }

  @override
  void dispose() {
    _enrollmentController.dispose();
    _fullNameController.dispose();
    _phoneController.dispose();
    _dobController.dispose();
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
      setState(() {
        _profileImageBytes = cropped.bytes;
        _imageCleared = false;
      });
      _checkChanges();
    } finally {
      if (mounted) {
        setState(() => _isPickingImage = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(
          bodyMedium: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
          bodyLarge: theme.textTheme.bodyLarge?.copyWith(fontSize: 14),
        ),
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.hideHeading) ...[
              // Headings
              Text(
                'Create Admin Profile',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colorScheme.onSurface,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Please provide all the necessary details!',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                  fontWeight: FontWeight.w400,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 48),
            ],

            // Avatar Section
            Center(
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: _pickImage,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      ClipOval(
                        child: Container(
                          width: 110,
                          height: 110,
                          color: colorScheme.tertiary.withValues(alpha: 0.2),
                          child: _profileImageBytes != null
                              ? Image.memory(
                                  _profileImageBytes!,
                                  width: 110,
                                  height: 110,
                                  fit: BoxFit.cover,
                                )
                              : (_existingProfileImageUrl != null &&
                                        _existingProfileImageUrl!.isNotEmpty
                                    ? Image(
                                        image: storageImageProvider(
                                          _existingProfileImageUrl!,
                                        ),
                                        width: 110,
                                        height: 110,
                                        fit: BoxFit.cover,
                                        frameBuilder:
                                            (
                                              context,
                                              child,
                                              frame,
                                              wasSync,
                                            ) => frame != null || wasSync
                                            ? child
                                            : Center(
                                                child: SizedBox(
                                                  width: 30,
                                                  height: 30,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        color: colorScheme
                                                            .tertiary,
                                                      ),
                                                ),
                                              ),
                                        errorBuilder:
                                            (context, error, stackTrace) =>
                                                Icon(
                                                  CupertinoIcons.person_solid,
                                                  size: 60,
                                                  color: colorScheme.tertiary,
                                                ),
                                      )
                                    : Icon(
                                        CupertinoIcons.person_solid,
                                        size: 60,
                                        color: colorScheme.tertiary,
                                      )),
                        ),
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
                          child: _isPickingImage
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  CupertinoIcons.camera_fill,
                                  color: colorScheme.onPrimary,
                                  size: 18,
                                ),
                        ),
                      ),
                      if (widget.prefill &&
                          (_profileImageBytes != null ||
                              (_existingProfileImageUrl != null &&
                                  _existingProfileImageUrl!.isNotEmpty)))
                        Positioned(
                          top: 0,
                          right: 0,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: _clearImage,
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: colorScheme.error,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: theme.scaffoldBackgroundColor,
                                    width: 3,
                                  ),
                                ),
                                child: Icon(
                                  Icons.close_rounded,
                                  color: colorScheme.onError,
                                  size: 16,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 32),

            // General Details Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 0.8),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Card Header
                  Row(
                    children: [
                      Icon(
                        CupertinoIcons
                            .person_crop_circle_fill, // Updated to profile icon for personal details
                        color: colorScheme.tertiary,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Personal Details',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Divider(
                    color: colorScheme.outline.withValues(alpha: 0.5),
                    height: 1,
                  ),
                  const SizedBox(height: 16),

                  CustomDropdown<String>(
                    value: _userType,
                    hintText: 'Select User Type',
                    title: 'User Type',
                    isRequired: true,
                    items: _userTypes.map((type) {
                      return DropdownMenuItem(
                        value: type,
                        child: Text(
                          type,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _userType = val);
                      }
                      _checkChanges();
                    },
                  ),
                  const SizedBox(height: 16),

                  if (_userType == 'I am an advocate') ...[
                    // Enrollment Number
                    CustomTextField(
                      controller: _enrollmentController,
                      title: 'Enrollement Number',
                      hintText: 'Enrollement Number',
                      validate: true,
                      isRequired: true,
                      onChanged: (_) => _checkChanges(),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Full Name
                  CustomTextField(
                    controller: _fullNameController,
                    title: 'Full Name',
                    hintText: 'Full Name',
                    validate: true,
                    isRequired: true,
                    capitalization: TextCapitalization.words,
                    onChanged: (_) => _checkChanges(),
                  ),
                  const SizedBox(height: 16),

                  // Phone Number
                  CustomTextField(
                    controller: _phoneController,
                    title: 'Phone Number',
                    hintText: 'Phone Number',
                    validate: true,
                    isRequired: false,
                    isPhone: true,
                    onChanged: (_) => _checkChanges(),
                  ),
                  const SizedBox(height: 16),

                  // DOB
                  CustomTextField(
                    controller: _dobController,
                    title: 'DOB',
                    hintText: 'DOB',
                    validate: true,
                    isRequired: false,
                    readOnly: true,
                    showTrailingIcon: true,
                    trailingIcon: CupertinoIcons.calendar,
                    onTap: () async {
                      final date = await showDatePicker(
                        context: context,
                        initialDate: DateTime.now().subtract(
                          const Duration(days: 365 * 18),
                        ),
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
                        _dobController.text =
                            "${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}";
                        _checkChanges();
                      }
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 40),

            // Submit Button
            SizedBox(
              width: double.infinity,
              height: 40,
              child: ElevatedButton(
                onPressed: (_isSaving || (widget.prefill && !_hasChanges))
                    ? null
                    : () async {
                        if (_formKey.currentState!.validate()) {
                          if (!Globals.checkInternetWithToast()) return;
                          final currentUser = Globals.userDetails;
                          if (currentUser == null) return;

                          final name = _fullNameController.text;
                          final phone = _phoneController.text;
                          final dob = _dobController.text;
                          final enrolmentNo = _enrollmentController.text;
                          final isAdvocate = _userType == 'I am an advocate';

                          DateTime? parsedDob;
                          if (dob.isNotEmpty) {
                            try {
                              final parts = dob.split('/');
                              if (parts.length == 3) {
                                parsedDob = DateTime(
                                  int.parse(parts[2]),
                                  int.parse(parts[1]),
                                  int.parse(parts[0]),
                                );
                              }
                            } catch (e) {
                              debugPrint('Date parse error: $e');
                            }
                          }

                          setState(() => _isSaving = true);

                          final navigator = Navigator.of(context);
                          final isCompact = AppBreakpoints.isCompact(context);

                          bool success = false;
                          try {
                            final oldImageUrl = widget.prefill
                                ? currentUser.userImage
                                : null;
                            String? imageUrl;
                            if (_profileImageBytes != null) {
                              final filePath =
                                  'userImage/${currentUser.id}_${DateTime.now().millisecondsSinceEpoch}.${ImageCropPreset.profilePhoto.fileExtension}';

                              await SupabaseStorageService.uploadFile(
                                objectKey: filePath,
                                bytes: _profileImageBytes!,
                                contentType:
                                    SupabaseStorageService.inferContentType(
                                      filePath,
                                    ),
                              ).timeout(
                                const Duration(seconds: 20),
                                onTimeout: () =>
                                    throw TimeoutException('timeout'),
                              );

                              imageUrl = SupabaseStorageService.getObjectUrl(
                                filePath,
                              );
                            }

                            final Map<String, dynamic> updates = {
                              'name': name,
                              'phone_number': phone,
                              'has_enrolement_no': isAdvocate,
                              'enrolement_number': enrolmentNo,
                              'designation_id':
                                  'c102c505-96c6-46dc-938f-1a34dd0389d5',
                              'user_details_created': true,
                            };
                            if (parsedDob != null) {
                              updates['dob'] = parsedDob.toIso8601String();
                            }
                            if (imageUrl != null) {
                              updates['user_image'] = imageUrl;
                            } else if (_imageCleared) {
                              updates['user_image'] = null;
                              updates['user_image_size'] = null;
                            }

                            await SupabaseStorageService.discardUploadIfFails(
                              imageUrl,
                              // An update by id is safe to repeat, so ride
                              // out a dropped connection instead of failing.
                              () => retryTransient(
                                () => Supabase.instance.client
                                    .from('users')
                                    .update(updates)
                                    .eq('id', currentUser.id)
                                    .timeout(
                                      const Duration(seconds: 15),
                                      onTimeout: () =>
                                          throw TimeoutException('timeout'),
                                    ),
                              ),
                            );

                            // Delete the previous image now that the update succeeded:
                            // replaced by a new upload, or cleared without a replacement.
                            if (oldImageUrl != null &&
                                oldImageUrl.isNotEmpty &&
                                ((imageUrl != null &&
                                        oldImageUrl != imageUrl) ||
                                    (imageUrl == null && _imageCleared))) {
                              await SupabaseStorageService.deleteFileByUrl(
                                fileUrl: oldImageUrl,
                              );
                            }

                            // Update Hive
                            final updatedJson = currentUser.toJson()
                              ..['name'] = name
                              ..['phone_number'] = phone
                              ..['dob'] = (parsedDob ?? currentUser.dob)
                                  ?.toIso8601String()
                              ..['has_enrolement_no'] = isAdvocate
                              ..['enrolement_number'] = enrolmentNo
                              ..['designation_id'] =
                                  'c102c505-96c6-46dc-938f-1a34dd0389d5'
                              ..['user_details_created'] = true;
                            if (imageUrl != null) {
                              updatedJson['user_image'] = imageUrl;
                            } else if (_imageCleared) {
                              updatedJson['user_image'] = null;
                              updatedJson['user_image_size'] = null;
                            }
                            final updatedUser = UserModel.fromJson(updatedJson);
                            Globals.userDetails = updatedUser;
                            success = true;
                          } catch (e) {
                            debugPrint('User onboarding save failed: $e');
                            if (isTransientNetworkError(e)) {
                              ToastService.show(
                                'Please check network connectivity or try after some time',
                                type: ToastType.error,
                              );
                            } else {
                              ToastService.show(
                                e is PostgrestException && e.message.isNotEmpty
                                    ? 'Failed to save details: ${e.message}'
                                    : 'Failed to save details. Please try again.',
                                type: ToastType.error,
                              );
                            }
                          }

                          if (success) {
                            if (!mounted) return;
                            if (widget.prefill) {
                              _saveInitialValues();
                              setState(() => _hasChanges = false);
                              ToastService.show(
                                'Profile updated successfully',
                                type: ToastType.success,
                              );
                            } else if (isCompact) {
                              navigator.pushReplacement(
                                MaterialPageRoute(
                                  builder: (_) => const FirmDetailsPage(),
                                ),
                              );
                            } else {
                              ToastService.show(
                                'Details saved successfully.',
                                type: ToastType.success,
                              );
                              if (context.mounted) {
                                // Just close this step. HomePageWeb's
                                // _checkOnboarding() runs when this dialog's
                                // route completes and pushes the Firm Details
                                // step if it is still needed. Chaining it here
                                // as well would stack two firm dialogs, so the
                                // second one stays visible after the first is
                                // submitted.
                                navigator.pop();
                              }
                            }
                          }
                          if (mounted) {
                            setState(() => _isSaving = false);
                          }
                        } else {
                          ToastService.show(
                            'Please fill all the required fields',
                            type: ToastType.error,
                          );
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: colorScheme.primary,
                  foregroundColor: colorScheme.onPrimary,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 0),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  textStyle: const TextStyle(
                    fontFamily: AppTextStyles.fontFamily,
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                child: _isSaving
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            Colors.white,
                          ),
                        ),
                      )
                    : Text(
                        widget.prefill
                            ? 'Save Changes'
                            : 'Update Details & Next',
                      ),
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
