import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:avdok/all_pages_and_component_tree/Home/Common/adaptive_home_page.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:avdok/Global/theme/app_text_styles.dart';
import '../../../Global/toast/toast_service.dart';
import '../../../Global/Components/image_crop/pick_and_crop_image.dart';
import '../../../Global/widgets/custom_dropdown.dart';
import '../../../Global/widgets/custom_textfield.dart';
import '../../../Global/widgets/file_viewer.dart' show storageImageProvider;
import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../../services/supabase_storage_service.dart';
import '../../../services/transient_retry.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../services/auth_services.dart';
import '../../../services/globals.dart';
import '../../../models/firm_model.dart';
import '../../../database/sync_to_drift_and_subscribe.dart';
import '../../../Global/Constants/states.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../Global/functions/financial_year.dart';

class FirmDetailsCompCommonChild extends StatefulWidget {
  const FirmDetailsCompCommonChild({
    super.key,
    this.hideHeading = false,
    this.prefill = false,
  });

  final bool hideHeading;
  final bool prefill;

  @override
  State<FirmDetailsCompCommonChild> createState() =>
      _FirmDetailsCompCommonChildState();
}

class _FirmDetailsCompCommonChildState
    extends State<FirmDetailsCompCommonChild> {
  final _formKey = GlobalKey<FormState>();

  String? _existingFirmLogoUrl;
  Uint8List? _firmLogoBytes;
  bool _logoCleared = false;
  bool _isPickingImage = false;
  bool _isSaving = false;
  bool _hasChanges = false;

  // Initial values for change detection
  String _initialFirmName = '';
  String _initialEmail = '';
  String _initialPhone = '';
  String _initialWebsite = '';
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

  // Basic Details
  final _firmNameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _websiteController = TextEditingController();
  final _estDateController = TextEditingController();
  // Month the organization's financial year starts in (1 = Jan … 12 = Dec).
  int _fyStartMonth = FinancialYear.defaultStartMonth;

  // Address
  final _landmarkController = TextEditingController();
  final _cityController = TextEditingController();
  final _pincodeController = TextEditingController();
  String? _selectedState;

  // GST Details
  String? _gstRegType;
  final List<String> _gstRegTypes = ['Registered', 'Unregistered'];
  final _panController = TextEditingController();
  final _gstinController = TextEditingController();
  final _gstDateController = TextEditingController();

  // Trade Licence - Removed

  @override
  void initState() {
    super.initState();
    if (widget.prefill) {
      _prefillFromGlobals();
    }
    _saveInitialValues();
  }

  void _prefillFromGlobals() {
    final firm = Globals.firmDetails;
    if (firm != null) {
      _firmNameController.text = firm.firmName;
      _emailController.text = firm.email ?? '';
      _phoneController.text = firm.phone ?? '';
      _websiteController.text = firm.website ?? '';
      _landmarkController.text = firm.landmark ?? '';
      _cityController.text = firm.city ?? '';
      _pincodeController.text = firm.pincode ?? '';
      _selectedState = firm.state;
      _panController.text = firm.pancardNumber ?? '';
      _gstinController.text = firm.gstNumber ?? '';
      _existingFirmLogoUrl = firm.firmLogo;

      _gstRegType = firm.gstOrNonGst ? 'Registered' : 'Unregistered';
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

  void _saveInitialValues() {
    _initialFirmName = _firmNameController.text;
    _initialEmail = _emailController.text;
    _initialPhone = _phoneController.text;
    _initialWebsite = _websiteController.text;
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

  void _checkChanges() {
    if (!widget.prefill) return;
    final hasChanges =
        _firmNameController.text != _initialFirmName ||
        _emailController.text != _initialEmail ||
        _phoneController.text != _initialPhone ||
        _websiteController.text != _initialWebsite ||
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
        _firmLogoBytes != null ||
        _logoCleared;
    if (hasChanges != _hasChanges) {
      setState(() => _hasChanges = hasChanges);
    }
  }

  void _clearLogo() {
    setState(() {
      _firmLogoBytes = null;
      _existingFirmLogoUrl = null;
      _logoCleared = true;
    });
    _checkChanges();
  }

  @override
  void dispose() {
    _firmNameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _websiteController.dispose();
    _estDateController.dispose();
    _landmarkController.dispose();
    _cityController.dispose();
    _pincodeController.dispose();
    _panController.dispose();
    _gstinController.dispose();
    _gstDateController.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    if (_isPickingImage) return;
    setState(() => _isPickingImage = true);

    try {
      final cropped = await pickAndCropImage(
        context,
        preset: ImageCropPreset.firmLogo,
      );
      if (cropped == null || !mounted) return;
      setState(() {
        _firmLogoBytes = cropped.bytes;
        _logoCleared = false;
      });
      _checkChanges();
    } finally {
      if (mounted) {
        setState(() => _isPickingImage = false);
      }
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

  Future<void> _saveFirmEdit() async {
    final firm = Globals.firmDetails;
    if (firm == null) {
      ToastService.show(
        'Firm not found. Please log in again.',
        type: ToastType.error,
      );
      return;
    }
    if (!Globals.checkInternetWithToast()) return;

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
    bool success = false;

    try {
      final oldLogoUrl = firm.firmLogo;
      String? logoUrl;
      double? logoFileSize;
      if (_firmLogoBytes != null) {
        final filePath =
            'firmImage/${firm.ownerId}_${DateTime.now().millisecondsSinceEpoch}.${ImageCropPreset.firmLogo.fileExtension}';
        final bytes = _firmLogoBytes!;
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

      final Map<String, dynamic> firmData = {
        'firm_name': _firmNameController.text.trim(),
        'phone': _phoneController.text.trim().isEmpty
            ? null
            : _phoneController.text.trim(),
        'email': _emailController.text.trim().isEmpty
            ? null
            : _emailController.text.trim(),
        'website': _websiteController.text.trim().isEmpty
            ? null
            : _websiteController.text.trim(),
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
      } else if (_logoCleared) {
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
              (logoUrl == null && _logoCleared))) {
        await SupabaseStorageService.deleteFileByUrl(fileUrl: oldLogoUrl);
      }

      final updatedFirm = FirmModel(
        id: firm.id,
        createdAt: firm.createdAt,
        firmName: _firmNameController.text.trim(),
        email: firmData['email'] as String?,
        phone: firmData['phone'] as String?,
        website: firmData['website'] as String?,
        establishmentDate: _parseDate(_estDateController.text),
        landmark: _landmarkController.text.trim(),
        city: _cityController.text.trim(),
        pincode: _pincodeController.text.trim(),
        state: _selectedState,
        gstOrNonGst: _gstRegType == 'Registered',
        gstNumber:
            _gstRegType == 'Registered' &&
                _gstinController.text.trim().isNotEmpty
            ? _gstinController.text.trim()
            : null,
        pancardNumber: _panController.text.trim().isEmpty
            ? null
            : _panController.text.trim(),
        gstRegDate: _gstRegType == 'Registered'
            ? _parseDate(_gstDateController.text)
            : null,
        firmLogo: _logoCleared ? null : (logoUrl ?? firm.firmLogo),
        ownerId: firm.ownerId,
        usedStorage: firm.usedStorage,
        allocatedStorage: firm.allocatedStorage,
        firmLogoSize: _logoCleared ? null : (logoFileSize ?? firm.firmLogoSize),
        subscriptionId: firm.subscriptionId,
        paidUptoDate: firm.paidUptoDate,
        trialEndsAt: firm.trialEndsAt,
        fyStartMonth: _fyStartMonth,
      );
      Globals.firmDetails = updatedFirm;
      success = true;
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
        debugPrint(e.toString());
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }

    if (success) {
      _saveInitialValues();
      setState(() => _hasChanges = false);
      ToastService.show(
        'Firm details updated successfully',
        type: ToastType.success,
      );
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
                'Setup your Firm',
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colorScheme.onSurface,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Text(
                'Provide your legal practice details to start managing cases and your team.',
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                  fontWeight: FontWeight.w400,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 48),
            ],

            // Firm Logo Section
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
                          child: _firmLogoBytes != null
                              ? Image.memory(
                                  _firmLogoBytes!,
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
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        color: colorScheme
                                                            .tertiary,
                                                      ),
                                                ),
                                              ),
                                        errorBuilder:
                                            (
                                              context,
                                              error,
                                              stackTrace,
                                            ) => Icon(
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
                          (_firmLogoBytes != null ||
                              (_existingFirmLogoUrl != null &&
                                  _existingFirmLogoUrl!.isNotEmpty)))
                        Positioned(
                          top: 0,
                          right: 0,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              onTap: _clearLogo,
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

            // Basic Details Card
            _buildCard(
              title: 'Basic details',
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
                  controller: _emailController,
                  title: 'Email',
                  hintText: 'Enter Email',
                  isEmail: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => _checkChanges(),
                ),
                const SizedBox(height: 16),
                CustomTextField(
                  controller: _phoneController,
                  title: 'Phone',
                  hintText: 'Enter Phone Number',
                  isPhone: true,
                  onChanged: (_) => _checkChanges(),
                ),
                const SizedBox(height: 16),
                CustomTextField(
                  controller: _websiteController,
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

            // Gst Details Card
            _buildCard(
              title: 'Gst Details',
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
                    title: 'Gst Number',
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

            const SizedBox(height: 24),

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
                          if (widget.prefill) {
                            await _saveFirmEdit();
                            return;
                          }
                          if (!Globals.checkInternetWithToast()) return;
                          final currentUser = AuthService.currentUser;
                          if (currentUser == null) {
                            ToastService.show(
                              'User not found. Please log in again.',
                              type: ToastType.error,
                            );
                            return;
                          }

                          setState(() => _isSaving = true);
                          final navigator = Navigator.of(context);
                          final isCompact = AppBreakpoints.isCompact(context);
                          bool success = false;

                          try {
                            String? logoUrl;
                            double? logoFileSize;
                            // Upload firm logo if set
                            if (_firmLogoBytes != null) {
                              final filePath =
                                  'firmImage/${currentUser.id}_${DateTime.now().millisecondsSinceEpoch}.${ImageCropPreset.firmLogo.fileExtension}';

                              final bytes = _firmLogoBytes!;
                              logoFileSize = bytes.lengthInBytes.toDouble();
                              await SupabaseStorageService.uploadFile(
                                objectKey: filePath,
                                bytes: bytes,
                                contentType:
                                    SupabaseStorageService.inferContentType(
                                      filePath,
                                    ),
                              ).timeout(
                                const Duration(seconds: 20),
                                onTimeout: () =>
                                    throw TimeoutException('timeout'),
                              );

                              logoUrl = SupabaseStorageService.getObjectUrl(
                                filePath,
                              );
                            }

                            // Insert firm data
                            final firmData = {
                              'firm_name': _firmNameController.text.trim(),
                              'phone': _phoneController.text.trim().isEmpty
                                  ? null
                                  : _phoneController.text.trim(),
                              'email': _emailController.text.trim().isEmpty
                                  ? null
                                  : _emailController.text.trim(),
                              'website': _websiteController.text.trim().isEmpty
                                  ? null
                                  : _websiteController.text.trim(),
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
                              'pancard_number':
                                  _panController.text.trim().isEmpty
                                  ? null
                                  : _panController.text.trim(),
                              'gst_reg_date': _gstRegType == 'Registered'
                                  ? _parseDate(
                                      _gstDateController.text,
                                    )?.toIso8601String()
                                  : null,
                              'firm_logo': logoUrl,
                              'firm_logo_size': logoFileSize,
                              'owner_id': currentUser.id,
                              'fy_start_month': _fyStartMonth,
                            };

                            final client = Supabase.instance.client;
                            final userRowId = Globals.userDetails!.id;
                            const netTimeout = Duration(seconds: 15);
                            Never onNetTimeout() =>
                                throw TimeoutException('timeout');

                            // A previous attempt may already have created the
                            // firm (its reply was lost, or linking it to the
                            // user failed). Reuse that firm instead of
                            // inserting another: the server only lets
                            // users.firm_id be set while it is still empty, so
                            // a second firm could never be linked and every
                            // retry would fail with "Failed to save".
                            final linkedFirmId =
                                (await retryTransient(
                                      () => client
                                          .from('users')
                                          .select('firm_id')
                                          .eq('id', userRowId)
                                          .maybeSingle()
                                          .timeout(
                                            netTimeout,
                                            onTimeout: onNetTimeout,
                                          ),
                                    ))?['firm_id']
                                    as String?;
                            final Map<String, dynamic>?
                            existingFirm = await retryTransient(
                              () => linkedFirmId != null
                                  ? client
                                        .from('firms')
                                        .select()
                                        .eq('id', linkedFirmId)
                                        .maybeSingle()
                                        .timeout(
                                          netTimeout,
                                          onTimeout: onNetTimeout,
                                        )
                                  : client
                                        .from('firms')
                                        .select()
                                        .eq('owner_id', currentUser.id)
                                        .or(
                                          'row_deleted.is.null,row_deleted.eq.false',
                                        )
                                        .order('created_at')
                                        .limit(1)
                                        .maybeSingle()
                                        .timeout(
                                          netTimeout,
                                          onTimeout: onNetTimeout,
                                        ),
                            );

                            final Map<String, dynamic> newFirmReturn;
                            if (existingFirm == null) {
                              newFirmReturn =
                                  await SupabaseStorageService.discardUploadIfFails(
                                    logoUrl,
                                    () => client
                                        .from('firms')
                                        .insert(firmData)
                                        .select()
                                        .single()
                                        .timeout(
                                          netTimeout,
                                          onTimeout: onNetTimeout,
                                        ),
                                  );
                            } else {
                              // Keep the logo from the earlier attempt unless
                              // a new one was picked.
                              final update = Map<String, dynamic>.of(firmData);
                              if (logoUrl == null) {
                                update.remove('firm_logo');
                                update.remove('firm_logo_size');
                              }
                              newFirmReturn =
                                  await SupabaseStorageService.discardUploadIfFails(
                                    logoUrl,
                                    () => retryTransient(
                                      () => client
                                          .from('firms')
                                          .update(update)
                                          .eq('id', existingFirm['id'])
                                          .select()
                                          .single()
                                          .timeout(
                                            netTimeout,
                                            onTimeout: onNetTimeout,
                                          ),
                                    ),
                                  );
                              final oldLogo = existingFirm['firm_logo'];
                              if (logoUrl != null &&
                                  oldLogo is String &&
                                  oldLogo.isNotEmpty &&
                                  oldLogo != logoUrl) {
                                await SupabaseStorageService.deleteFileByUrl(
                                  fileUrl: oldLogo,
                                );
                              }
                            }

                            // Link the firm to the user. Safe to repeat.
                            await retryTransient(
                              () => client
                                  .from('users')
                                  .update({
                                    'firm_created': true,
                                    'firm_id': newFirmReturn['id'],
                                  })
                                  .eq('id', userRowId)
                                  .timeout(netTimeout, onTimeout: onNetTimeout),
                            );

                            // Update Globals and Hive
                            Globals.firmDetails = FirmModel.fromJson(
                              newFirmReturn,
                            );
                            if (Globals.userDetails != null) {
                              Globals.userDetails = Globals.userDetails!
                                  .copyWith(
                                    firmCreated: true,
                                    firmId: newFirmReturn['id'],
                                  );
                            }

                            success = true;
                          } catch (e) {
                            debugPrint('Firm onboarding save failed: $e');
                            if (isTransientNetworkError(e)) {
                              ToastService.show(
                                'Please check network connectivity or try after some time',
                                type: ToastType.error,
                              );
                            } else {
                              ToastService.show(
                                e is PostgrestException && e.message.isNotEmpty
                                    ? 'Failed to save firm details: ${e.message}'
                                    : 'Failed to save firm details. Please try again.',
                                type: ToastType.error,
                              );
                            }
                          } finally {
                            if (mounted) setState(() => _isSaving = false);
                          }

                          if (success) {
                            if (!mounted) return;
                            if (isCompact) {
                              navigator.pushReplacement(
                                MaterialPageRoute(
                                  builder: (context) =>
                                      const AdaptiveHomePage(),
                                ),
                              );
                            } else {
                              ToastService.show(
                                'Firm details saved successfully',
                                type: ToastType.success,
                              );
                              if (mounted && context.mounted) {
                                navigator.pop();
                                SyncToDriftAndSubscribe.syncAll(
                                  context: context,
                                  initialSync: true,
                                );
                              }
                            }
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
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : Text(
                        widget.prefill
                            ? 'Save Changes'
                            : 'Create Firm & Continue',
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
