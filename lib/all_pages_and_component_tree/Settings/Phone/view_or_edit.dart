import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import '../../../services/supabase_storage_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../services/globals.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/Components/image_crop/pick_and_crop_image.dart';
import '../../../Global/widgets/custom_dropdown.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../Global/widgets/file_viewer.dart' show storageImageProvider;
import '../../../Global/Constants/states.dart';
import '../../../models/firm_model.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/functions/financial_year.dart';
import '../../../models/user_model.dart';

enum ViewOrEditType { profile, firm }

class ViewOrEditPage extends StatefulWidget {
  final ViewOrEditType type;

  const ViewOrEditPage({super.key, required this.type});

  @override
  State<ViewOrEditPage> createState() => _ViewOrEditPageState();
}

class _ViewOrEditPageState extends State<ViewOrEditPage> {
  final _formKey = GlobalKey<FormState>();
  bool _isSaving = false;
  bool _hasChanges = false;

  // User details controllers
  CroppedImage? _profileImage;
  String? _existingProfileImageUrl;
  bool _profileImageCleared = false;
  bool _isPickingImage = false;
  String? _userType;
  final _enrollmentController = TextEditingController();
  final _fullNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _dobController = TextEditingController();
  final List<String> _userTypes = ['I am an advocate', 'I am not an advocate'];

  // Firm details controllers
  CroppedImage? _firmLogo;
  String? _existingFirmLogoUrl;
  bool _firmLogoCleared = false;
  final _firmNameController = TextEditingController();
  final _firmEmailController = TextEditingController();
  final _firmPhoneController = TextEditingController();
  final _firmWebsiteController = TextEditingController();
  final _estDateController = TextEditingController();
  final _landmarkController = TextEditingController();
  final _cityController = TextEditingController();
  final _pincodeController = TextEditingController();
  String? _selectedState;
  String? _gstRegType;
  final List<String> _gstRegTypes = ['Registered', 'Unregistered'];
  final _panController = TextEditingController();
  final _gstinController = TextEditingController();
  final _gstDateController = TextEditingController();
  // Month the organization's financial year starts in (1 = Jan … 12 = Dec).
  int _fyStartMonth = FinancialYear.defaultStartMonth;

  // Initial values for change detection
  String _initialFullName = '';
  String _initialPhone = '';
  String _initialEnrollment = '';
  String _initialDob = '';
  String _initialUserType = '';

  String _initialFirmName = '';
  String _initialFirmEmail = '';
  String _initialFirmPhone = '';
  String _initialFirmWebsite = '';
  String _initialEstDate = '';
  String _initialLandmark = '';
  String _initialCity = '';
  String _initialPincode = '';
  String? _initialState;
  String _initialPan = '';
  String _initialGstin = '';
  String _initialGstDate = '';
  String? _initialGstRegType;
  int _initialFyStartMonth = FinancialYear.defaultStartMonth;

  @override
  void initState() {
    super.initState();
    _prefillData();
  }

  void _prefillData() {
    if (widget.type == ViewOrEditType.profile) {
      final user = Globals.userDetails;
      if (user != null) {
        _fullNameController.text = user.name ?? '';
        _phoneController.text = user.phoneNumber ?? '';
        _enrollmentController.text = user.enrolementNumber ?? '';
        _existingProfileImageUrl = user.userImage;

        if (user.hasEnrolementNo) {
          _userType = 'I am an advocate';
        } else {
          _userType = 'I am not an advocate';
        }

        if (user.dob != null) {
          final dob = user.dob!;
          _dobController.text =
              "${dob.day.toString().padLeft(2, '0')}/${dob.month.toString().padLeft(2, '0')}/${dob.year}";
        }
      } else {
        _userType = _userTypes.first;
      }
    } else {
      final firm = Globals.firmDetails;
      if (firm != null) {
        _firmNameController.text = firm.firmName;
        _firmEmailController.text = firm.email ?? '';
        _firmPhoneController.text = firm.phone ?? '';
        _firmWebsiteController.text = firm.website ?? '';
        _landmarkController.text = firm.landmark ?? '';
        _cityController.text = firm.city ?? '';
        _pincodeController.text = firm.pincode ?? '';
        _selectedState = firm.state;
        _panController.text = firm.pancardNumber ?? '';
        _gstinController.text = firm.gstNumber ?? '';
        _existingFirmLogoUrl = firm.firmLogo;

        if (firm.gstOrNonGst) {
          _gstRegType = 'Registered';
        } else {
          _gstRegType = 'Unregistered';
        }
        _fyStartMonth = FinancialYear.normalizeMonth(firm.fyStartMonth);

        if (firm.establishmentDate != null) {
          final est = firm.establishmentDate!;
          _estDateController.text =
              "${est.day.toString().padLeft(2, '0')}/${est.month.toString().padLeft(2, '0')}/${est.year}";
        }

        if (firm.gstRegDate != null) {
          final gstDate = firm.gstRegDate!;
          _gstDateController.text =
              "${gstDate.day.toString().padLeft(2, '0')}/${gstDate.month.toString().padLeft(2, '0')}/${gstDate.year}";
        }
      }
    }

    // Store initial values for change detection
    _saveInitialValues();
  }

  void _saveInitialValues() {
    if (widget.type == ViewOrEditType.profile) {
      _initialFullName = _fullNameController.text;
      _initialPhone = _phoneController.text;
      _initialEnrollment = _enrollmentController.text;
      _initialDob = _dobController.text;
      _initialUserType = _userType ?? '';
    } else {
      _initialFirmName = _firmNameController.text;
      _initialFirmEmail = _firmEmailController.text;
      _initialFirmPhone = _firmPhoneController.text;
      _initialFirmWebsite = _firmWebsiteController.text;
      _initialEstDate = _estDateController.text;
      _initialLandmark = _landmarkController.text;
      _initialCity = _cityController.text;
      _initialPincode = _pincodeController.text;
      _initialState = _selectedState;
      _initialPan = _panController.text;
      _initialGstin = _gstinController.text;
      _initialGstDate = _gstDateController.text;
      _initialGstRegType = _gstRegType;
      _initialFyStartMonth = _fyStartMonth;
    }
  }

  void _checkChanges() {
    bool hasChanges;
    if (widget.type == ViewOrEditType.profile) {
      hasChanges =
          _fullNameController.text != _initialFullName ||
          _phoneController.text != _initialPhone ||
          _enrollmentController.text != _initialEnrollment ||
          _dobController.text != _initialDob ||
          (_userType ?? '') != _initialUserType ||
          _profileImage != null ||
          _profileImageCleared;
    } else {
      hasChanges =
          _firmNameController.text != _initialFirmName ||
          _firmEmailController.text != _initialFirmEmail ||
          _firmPhoneController.text != _initialFirmPhone ||
          _firmWebsiteController.text != _initialFirmWebsite ||
          _estDateController.text != _initialEstDate ||
          _landmarkController.text != _initialLandmark ||
          _cityController.text != _initialCity ||
          _pincodeController.text != _initialPincode ||
          _selectedState != _initialState ||
          _panController.text != _initialPan ||
          _gstinController.text != _initialGstin ||
          _gstDateController.text != _initialGstDate ||
          _gstRegType != _initialGstRegType ||
          _fyStartMonth != _initialFyStartMonth ||
          _firmLogo != null ||
          _firmLogoCleared;
    }
    if (hasChanges != _hasChanges) {
      setState(() => _hasChanges = hasChanges);
    }
  }

  @override
  void dispose() {
    _enrollmentController.dispose();
    _fullNameController.dispose();
    _phoneController.dispose();
    _dobController.dispose();
    _firmNameController.dispose();
    _firmEmailController.dispose();
    _firmPhoneController.dispose();
    _firmWebsiteController.dispose();
    _estDateController.dispose();
    _landmarkController.dispose();
    _cityController.dispose();
    _pincodeController.dispose();
    _panController.dispose();
    _gstinController.dispose();
    _gstDateController.dispose();
    super.dispose();
  }

  Future<void> _pickImage({required bool isProfile}) async {
    if (_isPickingImage) return;
    setState(() => _isPickingImage = true);

    try {
      final cropped = await pickAndCropImage(
        context,
        preset: isProfile
            ? ImageCropPreset.profilePhoto
            : ImageCropPreset.firmLogo,
      );
      if (cropped == null || !mounted) return;
      setState(() {
        if (isProfile) {
          _profileImage = cropped;
          _profileImageCleared = false;
        } else {
          _firmLogo = cropped;
          _firmLogoCleared = false;
        }
      });
      _checkChanges();
    } finally {
      if (mounted) {
        setState(() => _isPickingImage = false);
      }
    }
  }

  void _clearProfileImage() {
    setState(() {
      _profileImage = null;
      _existingProfileImageUrl = null;
      _profileImageCleared = true;
    });
    _checkChanges();
  }

  void _clearFirmLogo() {
    setState(() {
      _firmLogo = null;
      _existingFirmLogoUrl = null;
      _firmLogoCleared = true;
    });
    _checkChanges();
  }

  Future<void> _selectDate(TextEditingController controller) async {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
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
      _checkChanges();
    }
  }

  DateTime? _parseDate(String dateStr) {
    if (dateStr.isEmpty) return null;
    try {
      final parts = dateStr.split('/');
      if (parts.length == 3) {
        return DateTime(
          int.parse(parts[2]),
          int.parse(parts[1]),
          int.parse(parts[0]),
        );
      }
    } catch (e) {
      debugPrint('Date parse error: $e');
    }
    return null;
  }

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) {
      ToastService.show(
        'Please fill all required fields',
        type: ToastType.error,
      );
      return;
    }

    if (!Globals.checkInternetWithToast()) return;
    final currentUser = Globals.userDetails;
    if (currentUser == null) return;

    setState(() => _isSaving = true);

    try {
      final oldImageUrl = currentUser.userImage;
      String? imageUrl;
      if (_profileImage != null) {
        final filePath =
            'userImage/${currentUser.id}_${DateTime.now().millisecondsSinceEpoch}.${_profileImage!.extension}';
        final bytes = _profileImage!.bytes;
        await SupabaseStorageService.uploadFile(
          objectKey: filePath,
          bytes: bytes,
          contentType: SupabaseStorageService.inferContentType(filePath),
        ).timeout(
          const Duration(seconds: 20),
          onTimeout: () => throw TimeoutException('timeout'),
        );
        imageUrl = SupabaseStorageService.getObjectUrl(filePath);
      }

      final name = _fullNameController.text;
      final phone = _phoneController.text;
      final dob = _dobController.text;
      final enrolmentNo = _enrollmentController.text;
      final isAdvocate = _userType == 'I am an advocate';

      DateTime? parsedDob;
      if (dob.isNotEmpty) {
        parsedDob = _parseDate(dob);
      }

      final Map<String, dynamic> updates = {
        'name': name,
        'phone_number': phone,
        'has_enrolement_no': isAdvocate,
        'enrolement_number': enrolmentNo,
        'user_details_created': true,
      };
      if (parsedDob != null) {
        updates['dob'] = parsedDob.toIso8601String();
      }
      if (imageUrl != null) {
        updates['user_image'] = imageUrl;
      } else if (_profileImageCleared) {
        updates['user_image'] = null;
        updates['user_image_size'] = null;
      }

      await SupabaseStorageService.discardUploadIfFails(
        imageUrl,
        () => Supabase.instance.client
            .from('users')
            .update(updates)
            .eq('id', currentUser.id)
            .timeout(
              const Duration(seconds: 15),
              onTimeout: () => throw TimeoutException('timeout'),
            ),
      );

      // Delete the previous image now that the update succeeded: replaced by a
      // new upload, or cleared without a replacement.
      if (oldImageUrl != null &&
          oldImageUrl.isNotEmpty &&
          ((imageUrl != null && oldImageUrl != imageUrl) ||
              (imageUrl == null && _profileImageCleared))) {
        await SupabaseStorageService.deleteFileByUrl(fileUrl: oldImageUrl);
      }

      final updatedJson = currentUser.toJson()
        ..['name'] = name
        ..['phone_number'] = phone
        ..['dob'] = (parsedDob ?? currentUser.dob)?.toIso8601String()
        ..['has_enrolement_no'] = isAdvocate
        ..['enrolement_number'] = enrolmentNo
        ..['user_details_created'] = true;
      if (imageUrl != null) {
        updatedJson['user_image'] = imageUrl;
      } else if (_profileImageCleared) {
        updatedJson['user_image'] = null;
        updatedJson['user_image_size'] = null;
      }
      Globals.userDetails = UserModel.fromJson(updatedJson);

      if (mounted) {
        ToastService.show(
          'Profile updated successfully',
          type: ToastType.success,
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (e is TimeoutException) {
        ToastService.show(
          'Please check network connectivity or try after some time',
          type: ToastType.error,
        );
      } else {
        ToastService.show(
          'Failed to update profile. Please try again.',
          type: ToastType.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _saveFirm() async {
    if (!_formKey.currentState!.validate()) {
      ToastService.show(
        'Please fill all required fields',
        type: ToastType.error,
      );
      return;
    }

    if (!Globals.checkInternetWithToast()) return;
    final firm = Globals.firmDetails;
    if (firm == null) return;

    // Moving the financial year re-groups everything that is split by year
    // (reports, leave balances, holidays, payroll, invoice numbering).
    if (_fyStartMonth != _initialFyStartMonth) {
      final confirmed = await ConfirmationDialog.show(
        context: context,
        title: 'Change Financial Year',
        message:
            'The financial year will start in '
            '${FinancialYear.monthNames[_fyStartMonth - 1]} instead of '
            '${FinancialYear.monthNames[_initialFyStartMonth - 1]}. Reports, '
            'leave balances, holiday lists, payroll and invoice numbering '
            'will be grouped by the new financial year from now on. Leave '
            'packages and holiday lists made for the old financial years are '
            'not moved. Continue?',
        confirmText: 'Change',
        icon: CupertinoIcons.calendar,
        onConfirm: () {},
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _isSaving = true);

    try {
      final oldLogoUrl = firm.firmLogo;
      String? logoUrl;
      double? logoFileSize;

      if (_firmLogo != null) {
        final filePath =
            'firmImage/${firm.ownerId}_${DateTime.now().millisecondsSinceEpoch}.${_firmLogo!.extension}';
        final bytes = _firmLogo!.bytes;
        logoFileSize = bytes.lengthInBytes.toDouble();
        await SupabaseStorageService.uploadFile(
          objectKey: filePath,
          bytes: bytes,
          contentType: SupabaseStorageService.inferContentType(filePath),
        ).timeout(
          const Duration(seconds: 20),
          onTimeout: () => throw TimeoutException('timeout'),
        );
        logoUrl = SupabaseStorageService.getObjectUrl(filePath);
      }

      final firmData = {
        'firm_name': _firmNameController.text.trim(),
        'email': _firmEmailController.text.trim().isEmpty
            ? null
            : _firmEmailController.text.trim(),
        'phone': _firmPhoneController.text.trim().isEmpty
            ? null
            : _firmPhoneController.text.trim(),
        'website': _firmWebsiteController.text.trim().isEmpty
            ? null
            : _firmWebsiteController.text.trim(),
        'establishment_date': _parseDate(
          _estDateController.text,
        )?.toIso8601String(),
        'landmark': _landmarkController.text.trim(),
        'city': _cityController.text.trim(),
        'pincode': _pincodeController.text.trim(),
        'state': _selectedState,
        'gst_or_non_gst': _gstRegType == 'Registered',
        'gst_number':
            _gstRegType == 'Registered' &&
                _gstinController.text.trim().isNotEmpty
            ? _gstinController.text.trim()
            : null,
        'pancard_number': _panController.text.trim().isEmpty
            ? null
            : _panController.text.trim(),
        'gst_reg_date': _gstRegType == 'Registered'
            ? _parseDate(_gstDateController.text)?.toIso8601String()
            : null,
        'fy_start_month': _fyStartMonth,
      };

      if (logoUrl != null) {
        firmData['firm_logo'] = logoUrl;
        firmData['firm_logo_size'] = logoFileSize;
      } else if (_firmLogoCleared) {
        firmData['firm_logo'] = null;
        firmData['firm_logo_size'] = null;
      }

      await SupabaseStorageService.discardUploadIfFails(
        logoUrl,
        () => Supabase.instance.client
            .from('firms')
            .update(firmData)
            .eq('id', firm.id)
            .timeout(
              const Duration(seconds: 15),
              onTimeout: () => throw TimeoutException('timeout'),
            ),
      );

      // Delete the previous logo now that the update succeeded: replaced by a
      // new upload, or cleared without a replacement.
      if (oldLogoUrl != null &&
          oldLogoUrl.isNotEmpty &&
          ((logoUrl != null && oldLogoUrl != logoUrl) ||
              (logoUrl == null && _firmLogoCleared))) {
        await SupabaseStorageService.deleteFileByUrl(fileUrl: oldLogoUrl);
      }

      final updatedFirm = FirmModel.fromJson({...firm.toJson(), ...firmData});
      Globals.firmDetails = updatedFirm;

      if (mounted) {
        ToastService.show(
          'Firm details updated successfully',
          type: ToastType.success,
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (e is TimeoutException) {
        ToastService.show(
          'Please check network connectivity or try after some time',
          type: ToastType.error,
        );
      } else {
        ToastService.show(
          'Failed to update firm details. Please try again.',
          type: ToastType.error,
        );
      }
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
    final isProfile = widget.type == ViewOrEditType.profile;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: const AppBackButton(),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            isProfile ? 'Edit Profile' : 'Edit Firm',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Form(
          key: _formKey,
          child: isProfile
              ? _buildProfileForm(theme, colorScheme)
              : _buildFirmForm(theme, colorScheme),
        ),
      ),
    );
  }

  Widget _buildProfileForm(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => _pickImage(isProfile: true),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  ClipOval(
                    child: Container(
                      width: 110,
                      height: 110,
                      color: colorScheme.tertiary.withValues(alpha: 0.2),
                      child: _profileImage != null
                          ? Image.memory(
                              _profileImage!.bytes,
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
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: colorScheme.tertiary,
                                              ),
                                            ),
                                          ),
                                    errorBuilder:
                                        (context, error, stackTrace) => Icon(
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
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colorScheme.onPrimary,
                              ),
                            )
                          : Icon(
                              CupertinoIcons.camera_fill,
                              color: colorScheme.onPrimary,
                              size: 18,
                            ),
                    ),
                  ),
                  if (_profileImage != null ||
                      (_existingProfileImageUrl != null &&
                          _existingProfileImageUrl!.isNotEmpty))
                    Positioned(
                      top: 0,
                      right: 0,
                      child: GestureDetector(
                        onTap: _clearProfileImage,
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
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 32),

        _buildCard(
          title: 'Personal Details',
          icon: CupertinoIcons.person_crop_circle_fill,
          theme: theme,
          colorScheme: colorScheme,
          children: [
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
                  _checkChanges();
                }
              },
            ),
            const SizedBox(height: 16),
            if (_userType == 'I am an advocate') ...[
              CustomTextField(
                controller: _enrollmentController,
                title: 'Enrollment Number',
                hintText: 'Enrollment Number',
                validate: true,
                isRequired: true,
                onChanged: (_) => _checkChanges(),
              ),
              const SizedBox(height: 16),
            ],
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
            CustomTextField(
              controller: _dobController,
              title: 'DOB',
              hintText: 'DOB',
              validate: true,
              isRequired: false,
              readOnly: true,
              showTrailingIcon: true,
              trailingIcon: CupertinoIcons.calendar,
              onTap: () => _selectDate(_dobController),
            ),
          ],
        ),
        const SizedBox(height: 40),

        SizedBox(
          width: double.infinity,
          height: 40,
          child: ElevatedButton(
            onPressed: (_isSaving || !_hasChanges) ? null : _saveProfile,
            style: ElevatedButton.styleFrom(
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: _isSaving
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                : const Text('Save Changes'),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildFirmForm(ThemeData theme, ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: () => _pickImage(isProfile: false),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  ClipOval(
                    child: Container(
                      width: 110,
                      height: 110,
                      color: colorScheme.tertiary.withValues(alpha: 0.2),
                      child: _firmLogo != null
                          ? Image.memory(
                              _firmLogo!.bytes,
                              width: 110,
                              height: 110,
                              fit: BoxFit.cover,
                            )
                          : (_existingFirmLogoUrl != null &&
                                    _existingFirmLogoUrl!.isNotEmpty
                                ? Image(
                                    image: storageImageProvider(
                                      _existingFirmLogoUrl!,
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
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: colorScheme.tertiary,
                                              ),
                                            ),
                                          ),
                                    errorBuilder:
                                        (context, error, stackTrace) => Icon(
                                          CupertinoIcons.building_2_fill,
                                          size: 50,
                                          color: colorScheme.tertiary,
                                        ),
                                  )
                                : Icon(
                                    CupertinoIcons.building_2_fill,
                                    size: 50,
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
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colorScheme.onPrimary,
                              ),
                            )
                          : Icon(
                              CupertinoIcons.camera_fill,
                              color: colorScheme.onPrimary,
                              size: 18,
                            ),
                    ),
                  ),
                  if (_firmLogo != null ||
                      (_existingFirmLogoUrl != null &&
                          _existingFirmLogoUrl!.isNotEmpty))
                    Positioned(
                      top: 0,
                      right: 0,
                      child: GestureDetector(
                        onTap: _clearFirmLogo,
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
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 32),

        _buildCard(
          title: 'Basic Details',
          icon: CupertinoIcons.info_circle_fill,
          theme: theme,
          colorScheme: colorScheme,
          children: [
            CustomTextField(
              controller: _firmNameController,
              title: 'Firm Name',
              hintText: 'Enter Firm Name',
              validate: true,
              isRequired: true,
              capitalization: TextCapitalization.words,
              onChanged: (_) => _checkChanges(),
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _firmEmailController,
              title: 'Email',
              hintText: 'Enter Email',
              isEmail: true,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => _checkChanges(),
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _firmPhoneController,
              title: 'Phone',
              hintText: 'Enter Phone Number',
              isPhone: true,
              onChanged: (_) => _checkChanges(),
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _firmWebsiteController,
              title: 'Website',
              hintText: 'Enter Website',
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => _checkChanges(),
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _estDateController,
              title: 'Establishment Date',
              hintText: 'DD/MM/YYYY',
              validate: true,
              isRequired: true,
              readOnly: true,
              showTrailingIcon: true,
              trailingIcon: CupertinoIcons.calendar,
              onTap: () => _selectDate(_estDateController),
            ),
            const SizedBox(height: 16),
            CustomDropdown<int>(
              value: _fyStartMonth,
              title: 'Financial Year Starts In',
              hintText: 'Select Month',
              isRequired: true,
              items: [
                for (var m = 1; m <= 12; m++)
                  DropdownMenuItem<int>(
                    value: m,
                    child: Text(FinancialYear.monthNames[m - 1]),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() => _fyStartMonth = value);
                _checkChanges();
              },
            ),
            const SizedBox(height: 6),
            Text(
              'Financial year: ${FinancialYear(_fyStartMonth).rangeLabel(FinancialYear(_fyStartMonth).currentStartYear)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),

        _buildCard(
          title: 'Address',
          icon: CupertinoIcons.location_solid,
          theme: theme,
          colorScheme: colorScheme,
          children: [
            CustomTextField(
              controller: _landmarkController,
              title: 'Landmark',
              hintText: 'Enter Landmark',
              validate: true,
              isRequired: true,
              capitalization: TextCapitalization.words,
              onChanged: (_) => _checkChanges(),
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _cityController,
              title: 'City',
              hintText: 'Enter City',
              validate: true,
              isRequired: true,
              capitalization: TextCapitalization.words,
              onChanged: (_) => _checkChanges(),
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _pincodeController,
              title: 'Pincode',
              hintText: 'Enter Pincode',
              validate: true,
              isRequired: true,
              isOnlyNumber: true,
              onChanged: (_) => _checkChanges(),
            ),
            const SizedBox(height: 16),
            CustomDropdown<String>(
              value: _selectedState,
              hintText: 'Select State',
              title: 'State',
              isRequired: true,
              showSearch: true,
              searchHintText: 'Search state...',
              items: indianStates.map((state) {
                return DropdownMenuItem<String>(
                  value: state,
                  child: Text(state),
                );
              }).toList(),
              onChanged: (value) {
                setState(() {
                  _selectedState = value;
                });
                _checkChanges();
              },
            ),
          ],
        ),
        const SizedBox(height: 24),

        _buildCard(
          title: 'GST Details',
          icon: CupertinoIcons.doc_text_fill,
          theme: theme,
          colorScheme: colorScheme,
          children: [
            CustomDropdown<String>(
              value: _gstRegType,
              hintText: 'Select Registration Type',
              title: 'Registration type',
              isRequired: true,
              items: _gstRegTypes.map((type) {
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
                  setState(() => _gstRegType = val);
                  _checkChanges();
                }
              },
            ),
            const SizedBox(height: 16),
            CustomTextField(
              controller: _panController,
              title: 'Pancard Number',
              hintText: 'Enter Pancard Number',
              validate: true,
              isRequired: false,
              isPan: true,
              capitalization: TextCapitalization.characters,
              onChanged: (_) => _checkChanges(),
            ),
            if (_gstRegType == 'Registered') ...[
              const SizedBox(height: 16),
              CustomTextField(
                controller: _gstinController,
                title: 'GST Number',
                hintText: 'Enter GST Number',
                validate: true,
                isRequired: true,
                isGst: true,
                capitalization: TextCapitalization.characters,
                onChanged: (_) => _checkChanges(),
              ),
              const SizedBox(height: 16),
              CustomTextField(
                controller: _gstDateController,
                title: 'GST registration date',
                hintText: 'DD/MM/YYYY',
                validate: true,
                isRequired: false,
                readOnly: true,
                showTrailingIcon: true,
                trailingIcon: CupertinoIcons.calendar,
                onTap: () => _selectDate(_gstDateController),
              ),
            ],
          ],
        ),
        const SizedBox(height: 40),

        SizedBox(
          width: double.infinity,
          height: 40,
          child: ElevatedButton(
            onPressed: (_isSaving || !_hasChanges) ? null : _saveFirm,
            style: ElevatedButton.styleFrom(
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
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
                : const Text('Save Changes'),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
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
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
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
          Divider(color: colorScheme.outline.withValues(alpha: 0.5), height: 1),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }
}
