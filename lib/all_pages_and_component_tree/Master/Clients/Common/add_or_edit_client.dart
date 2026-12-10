import 'dart:convert';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../services/globals.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../database/database.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/Constants/states.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/Components/section_card.dart';

class AddOrEditClient extends StatefulWidget {
  final VoidCallback? onCreated;
  final Client? client;
  final bool edit;

  const AddOrEditClient({
    super.key,
    this.onCreated,
    this.client,
    this.edit = false,
  });

  @override
  State<AddOrEditClient> createState() => _AddOrEditClientState();
}

class _AddOrEditClientState extends State<AddOrEditClient> {
  final _formKey = GlobalKey<FormState>();

  // Basic Details
  String? _selectedClientType;
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _contactPersonController = TextEditingController();
  final _contactPersonDesignationController = TextEditingController();
  final _phoneController = TextEditingController();
  final _optionalPhoneController = TextEditingController();

  // Address
  final _fullAddressController = TextEditingController();
  String? _selectedState;
  final _pincodeController = TextEditingController();

  // Extra Contacts (Individual only)
  String? _selectedContactType;
  final _extraContactNameController = TextEditingController();
  final _extraPhoneController = TextEditingController();

  // Reference Details
  String? _selectedClientSource;
  final _refFirmNameController = TextEditingController();
  final _firmContactNumberController = TextEditingController();
  final _refFirmContactPersonNameController = TextEditingController();
  final _refFirmAddressController = TextEditingController();
  final _refFirmEmailController = TextEditingController();

  // GST (only shown when the firm itself is GST-registered)
  final _gstNumberController = TextEditingController();

  bool _isSaving = false;

  static final RegExp _gstinPattern = RegExp(
    r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$',
  );

  /// GSTIN is asked only for GST-registered firms: it decides B2B vs B2C and
  /// reverse charge in the GSTR-1 reports.
  bool get _firmHasGst =>
      Globals.firmDetails?.gstNumber?.trim().isNotEmpty == true;

  /// Value to save. When the field is hidden (firm without GST) an existing
  /// GSTIN is preserved instead of being wiped.
  String? get _gstNumberValue {
    if (!_firmHasGst) return widget.client?.gstNumber;
    final t = _gstNumberController.text.trim().toUpperCase();
    return t.isEmpty ? null : t;
  }

  @override
  void initState() {
    super.initState();
    if (widget.edit && widget.client != null) {
      debugPrint('=== EDIT MODE: Populating client data ===');
      debugPrint('Client ID: ${widget.client!.id}');
      debugPrint('Name: ${widget.client!.name}');
      debugPrint('Email: ${widget.client!.email}');
      debugPrint('Contact Number 1: ${widget.client!.contactNumber1}');
      debugPrint('Contact Number 2: ${widget.client!.contactNumber2}');
      debugPrint('Address: ${widget.client!.address}');
      debugPrint('State: ${widget.client!.state}');
      debugPrint('Pincode: ${widget.client!.pincode}');
      debugPrint('Org: ${widget.client!.org}');
      debugPrint('Fathers Name: ${widget.client!.fathersName}');
      debugPrint('Spouse Name: ${widget.client!.spouseName}');
      debugPrint('Contact Person: ${widget.client!.contactPersonNameForOrg}');
      debugPrint(
        'Contact Person Designation: ${widget.client!.contactPersonDesignationForOrg}',
      );

      // Populate form with existing client data
      _selectedClientType = widget.client!.org ? 'Organization' : 'Individual';
      _nameController.text = widget.client!.name ?? '';
      _emailController.text = widget.client!.email ?? '';
      _phoneController.text = widget.client!.contactNumber1 ?? '';
      _fullAddressController.text = widget.client!.address ?? '';
      _selectedState = widget.client!.state;
      _pincodeController.text = widget.client!.pincode ?? '';
      _selectedClientSource = widget.client!.clientSource;
      _refFirmNameController.text = widget.client!.refFirmName ?? '';
      _firmContactNumberController.text =
          widget.client!.firmContactNumber ?? '';
      _refFirmContactPersonNameController.text =
          widget.client!.refFirmContactPersonName ?? '';
      _refFirmAddressController.text = widget.client!.refFirmAddress ?? '';
      _refFirmEmailController.text = widget.client!.refFirmEmail ?? '';
      _gstNumberController.text = widget.client!.gstNumber ?? '';

      if (widget.client!.org) {
        _contactPersonController.text =
            widget.client!.contactPersonNameForOrg ?? '';
        _contactPersonDesignationController.text =
            widget.client!.contactPersonDesignationForOrg ?? '';
        _optionalPhoneController.text = widget.client!.contactNumber2 ?? '';
        debugPrint(
          'Organization mode - Contact Person: ${_contactPersonController.text}',
        );
        debugPrint(
          'Organization mode - Optional Phone: ${_optionalPhoneController.text}',
        );
      } else {
        _extraPhoneController.text = widget.client!.contactNumber2 ?? '';
        // Determine contact type from available data
        if (widget.client!.fathersName != null &&
            widget.client!.fathersName!.isNotEmpty) {
          _selectedContactType = 'Father';
          _extraContactNameController.text = widget.client!.fathersName!;
          debugPrint(
            'Individual mode - Father: ${_extraContactNameController.text}',
          );
        } else if (widget.client!.spouseName != null &&
            widget.client!.spouseName!.isNotEmpty) {
          _selectedContactType = 'Spouse';
          _extraContactNameController.text = widget.client!.spouseName!;
          debugPrint(
            'Individual mode - Spouse: ${_extraContactNameController.text}',
          );
        }
        debugPrint(
          'Individual mode - Extra Phone: ${_extraPhoneController.text}',
        );
      }

      debugPrint('Selected Client Type: $_selectedClientType');
      debugPrint('Selected Contact Type: $_selectedContactType');
      debugPrint('Phone Controller Text: ${_phoneController.text}');
      debugPrint('=========================================');
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _contactPersonController.dispose();
    _contactPersonDesignationController.dispose();
    _phoneController.dispose();
    _optionalPhoneController.dispose();
    _fullAddressController.dispose();
    _pincodeController.dispose();
    _extraContactNameController.dispose();
    _extraPhoneController.dispose();
    _refFirmNameController.dispose();
    _firmContactNumberController.dispose();
    _refFirmContactPersonNameController.dispose();
    _refFirmAddressController.dispose();
    _refFirmEmailController.dispose();
    _gstNumberController.dispose();
    super.dispose();
  }

  bool _checkHasChanges() {
    if (!widget.edit) {
      // Create mode: check if any field has data
      return _selectedClientType != null ||
          _nameController.text.isNotEmpty ||
          _emailController.text.isNotEmpty ||
          _contactPersonController.text.isNotEmpty ||
          _contactPersonDesignationController.text.isNotEmpty ||
          _phoneController.text.isNotEmpty ||
          _optionalPhoneController.text.isNotEmpty ||
          _fullAddressController.text.isNotEmpty ||
          _selectedState != null ||
          _pincodeController.text.isNotEmpty ||
          _selectedContactType != null ||
          _extraContactNameController.text.isNotEmpty ||
          _extraPhoneController.text.isNotEmpty ||
          _selectedClientSource != null ||
          _refFirmNameController.text.isNotEmpty ||
          _firmContactNumberController.text.isNotEmpty ||
          _refFirmContactPersonNameController.text.isNotEmpty ||
          _refFirmAddressController.text.isNotEmpty ||
          _refFirmEmailController.text.isNotEmpty ||
          _gstNumberController.text.isNotEmpty;
    }

    // Edit mode: check if values differ from original
    final initialType = widget.client!.org ? 'Organization' : 'Individual';
    if (_selectedClientType != initialType) {
      return true;
    }
    if (_nameController.text.trim() != (widget.client!.name ?? '')) {
      return true;
    }
    if (_emailController.text.trim() != (widget.client!.email ?? '')) {
      return true;
    }
    if (_phoneController.text.trim() != (widget.client!.contactNumber1 ?? '')) {
      return true;
    }
    if (_fullAddressController.text.trim() != (widget.client!.address ?? '')) {
      return true;
    }
    if (_selectedState != widget.client!.state) {
      return true;
    }
    if (_pincodeController.text.trim() != (widget.client!.pincode ?? '')) {
      return true;
    }
    if (_selectedClientSource != widget.client!.clientSource) {
      return true;
    }
    if (_refFirmNameController.text.trim() !=
        (widget.client!.refFirmName ?? '')) {
      return true;
    }
    if (_firmContactNumberController.text.trim() !=
        (widget.client!.firmContactNumber ?? '')) {
      return true;
    }
    if (_refFirmContactPersonNameController.text.trim() !=
        (widget.client!.refFirmContactPersonName ?? '')) {
      return true;
    }
    if (_refFirmAddressController.text.trim() !=
        (widget.client!.refFirmAddress ?? '')) {
      return true;
    }
    if (_refFirmEmailController.text.trim() !=
        (widget.client!.refFirmEmail ?? '')) {
      return true;
    }
    if (_firmHasGst &&
        _gstNumberController.text.trim().toUpperCase() !=
            (widget.client!.gstNumber ?? '')) {
      return true;
    }

    if (_selectedClientType == 'Organization') {
      if (_contactPersonController.text.trim() !=
          (widget.client!.contactPersonNameForOrg ?? '')) {
        return true;
      }
      if (_contactPersonDesignationController.text.trim() !=
          (widget.client!.contactPersonDesignationForOrg ?? '')) {
        return true;
      }
      if (_optionalPhoneController.text.trim() !=
          (widget.client!.contactNumber2 ?? '')) {
        return true;
      }
    } else {
      final originalContactType =
          (widget.client!.fathersName?.isNotEmpty ?? false)
          ? 'Father'
          : (widget.client!.spouseName?.isNotEmpty ?? false)
          ? 'Spouse'
          : null;
      if (_selectedContactType != originalContactType) {
        return true;
      }
      final originalExtraName = originalContactType == 'Father'
          ? widget.client!.fathersName!
          : originalContactType == 'Spouse'
          ? widget.client!.spouseName!
          : '';
      if (_extraContactNameController.text.trim() != originalExtraName) {
        return true;
      }
      if (_extraPhoneController.text.trim() !=
          (widget.client!.contactNumber2 ?? '')) {
        return true;
      }
    }

    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final useSidePanel = !AppBreakpoints.isCompact(context);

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
              'Are you sure you want to discard this client form? All entered data will be lost.',
          confirmText: 'Discard',
          isDestructive: true,
          icon: Icons.delete_outline_rounded,
          onConfirm: () => Navigator.pop(context),
        );
      },
      child: SafeArea(
        child: Container(
          width: useSidePanel ? 500 : double.infinity,
          constraints: BoxConstraints(
            maxWidth: useSidePanel ? 500 : double.infinity,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: useSidePanel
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
                          widget.edit ? 'Edit Client' : 'New Client',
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
                              'Are you sure you want to discard this client form? All entered data will be lost.',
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
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    onChanged: () => setState(() {}),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Referral Details Card
                        SectionCard(
                          title: 'Referral Details',
                          icon: CupertinoIcons.doc_person_fill,
                          children: [
                            CustomDropdown<String>(
                              value: _selectedClientSource,
                              title: 'Client Source',
                              hintText: 'Select Client Source',
                              isRequired: true,
                              validate: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'Direct',
                                  child: Text('Direct'),
                                ),
                                DropdownMenuItem(
                                  value: 'Referred',
                                  child: Text('Referred'),
                                ),
                              ],
                              onChanged: (val) {
                                setState(() {
                                  _selectedClientSource = val;
                                  if (val != 'Referred') {
                                    _refFirmNameController.clear();
                                    _firmContactNumberController.clear();
                                    _refFirmContactPersonNameController.clear();
                                    _refFirmAddressController.clear();
                                    _refFirmEmailController.clear();
                                  }
                                });
                              },
                            ),
                            if (_selectedClientSource == 'Referred') ...[
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _refFirmNameController,
                                title: 'Referred Firm Name',
                                hintText: 'Enter reference firm name',
                                validate: true,
                                isRequired: true,
                                capitalization: TextCapitalization.words,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _refFirmAddressController,
                                title: 'Referred Firm Address',
                                hintText: 'Enter firm address',
                                validate: true,
                                isRequired: true,
                                capitalization: TextCapitalization.words,
                                minLines: 3,
                                maxLines: 4,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _refFirmContactPersonNameController,
                                title: 'Referred Firm Contact Person',
                                hintText: 'Enter contact person name',
                                validate: false,
                                capitalization: TextCapitalization.words,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _firmContactNumberController,
                                title: 'Referred Firm Contact Number',
                                hintText: 'Enter firm contact number',
                                validate: false,
                                isPhone: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _refFirmEmailController,
                                title: 'Referred Firm Email',
                                hintText: 'Enter firm email address',
                                validate: true,
                                isEmail: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Basic Details Card
                        SectionCard(
                          title: 'Basic Details',
                          icon: CupertinoIcons.person_crop_circle_fill,
                          children: [
                            CustomDropdown<String>(
                              value: _selectedClientType,
                              title: 'Client Type',
                              hintText: 'Select Client Type',
                              isRequired: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'Individual',
                                  child: Text('Individual'),
                                ),
                                DropdownMenuItem(
                                  value: 'Organization',
                                  child: Text('Organization'),
                                ),
                              ],
                              onChanged: (val) {
                                setState(() {
                                  _selectedClientType = val;
                                  // Clear organization-specific fields when switching to Individual
                                  if (val == 'Individual') {
                                    _contactPersonController.clear();
                                    _contactPersonDesignationController.clear();
                                    _optionalPhoneController.clear();
                                  }
                                });
                              },
                            ),
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _nameController,
                              title: _selectedClientType == 'Organization'
                                  ? 'Organization Name'
                                  : 'Name',
                              hintText: _selectedClientType == 'Organization'
                                  ? 'Enter organization name'
                                  : 'Enter client name',
                              validate: true,
                              isRequired: true,
                              capitalization: TextCapitalization.words,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _emailController,
                              title: 'Email',
                              hintText: 'Enter email address',
                              validate: true,

                              isEmail: true,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            if (_selectedClientType == 'Organization') ...[
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _contactPersonController,
                                title: 'Contact Person Name',
                                hintText: 'Enter contact person name',
                                validate: true,
                                isRequired: true,
                                capitalization: TextCapitalization.words,
                                isOnlyText: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _contactPersonDesignationController,
                                title: 'Contact Person Designation',
                                hintText: 'Enter contact person designation',
                                validate: false,
                                capitalization: TextCapitalization.words,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),
                            CustomTextField(
                              controller: _phoneController,
                              title: 'Phone Number',
                              hintText: 'Enter phone number',
                              validate: true,
                              isRequired: true,
                              isPhone: true,
                              minLength: 10,
                              maxLength: 10,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                            if (_selectedClientType == 'Organization') ...[
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _optionalPhoneController,
                                title: 'Optional Phone Number',
                                hintText: 'Enter optional phone number',
                                validate: false,
                                isRequired: false,
                                isPhone: true,
                                minLength: 10,
                                maxLength: 10,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 24),

                        // Address Card
                        SectionCard(
                          title: 'Address',
                          icon: CupertinoIcons.location_solid,
                          children: [
                            CustomTextField(
                              controller: _fullAddressController,
                              title: 'Full Address',
                              hintText: 'Enter full address',
                              validate: true,
                              isRequired: true,
                              capitalization: TextCapitalization.words,
                              minLines: 3,
                              maxLines: 5,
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
                              isOnlyNumber: true,
                              minLength: 6,
                              maxLength: 6,
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),

                        // GST Card (GST-registered firms only)
                        if (_firmHasGst) ...[
                          SectionCard(
                            title: 'GST Details',
                            icon: CupertinoIcons.doc_text_fill,
                            children: [
                              CustomTextField(
                                controller: _gstNumberController,
                                title: 'Client GSTIN',
                                hintText: 'Leave empty if not GST-registered',
                                validate: true,
                                isGst: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Used for GSTR-1: clients with a GSTIN are reported as '
                                'B2B (legal services to them go under reverse charge); '
                                'clients without one are treated as unregistered.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurface.withValues(
                                    alpha: 0.55,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                        ],

                        // Extra Contacts Card (Individual only)
                        if (_selectedClientType == 'Individual') ...[
                          SectionCard(
                            title: 'Extra Contacts',
                            icon: CupertinoIcons.phone_fill,
                            children: [
                              CustomDropdown<String>(
                                value: _selectedContactType,
                                title: 'Contact Type',
                                hintText: 'Select Contact Type',

                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: 'Father',
                                    child: Text('Father'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'Spouse',
                                    child: Text('Spouse'),
                                  ),
                                ],
                                onChanged: (val) {
                                  setState(() => _selectedContactType = val);
                                },
                              ),
                              if (_selectedContactType != null) ...[
                                const SizedBox(height: 16),
                                CustomTextField(
                                  controller: _extraContactNameController,
                                  title: _selectedContactType == 'Father'
                                      ? "Father's Name"
                                      : "Spouse's Name",
                                  hintText: _selectedContactType == 'Father'
                                      ? "Enter father's name"
                                      : "Enter spouse's name",
                                  validate: true,

                                  capitalization: TextCapitalization.words,
                                  isOnlyText: true,
                                  fillColor: colorScheme.outline.withValues(
                                    alpha: 0.8,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _extraPhoneController,
                                title: 'Phone Number',
                                hintText: 'Enter phone number',
                                validate: true,

                                isOnlyNumber: true,
                                minLength: 10,
                                maxLength: 10,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                              ),
                            ],
                          ),
                        ],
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
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : Text(
                            widget.edit ? 'Update Client' : 'Create Client',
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

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;

    // Trigger form validation to show error borders
    final isValid = _formKey.currentState?.validate() ?? false;

    // Force rebuild to show error states on dropdowns
    setState(() {});

    if (!isValid) {
      ToastService.show(
        'Please fill all required fields correctly',
        type: ToastType.error,
      );
      return;
    }

    // Validate required dropdowns
    if (_selectedClientSource == null) {
      ToastService.show('Please select a client source', type: ToastType.error);
      return;
    }
    if (_selectedClientType == null) {
      ToastService.show('Please select a client type', type: ToastType.error);
      return;
    }
    if (_selectedState == null) {
      ToastService.show('Please select a state', type: ToastType.error);
      return;
    }
    final gst = _gstNumberValue;
    if (_firmHasGst && gst != null && !_gstinPattern.hasMatch(gst)) {
      ToastService.show(
        'Enter a valid 15-character GSTIN (e.g. 19ABCDE1234F1Z5)',
        type: ToastType.error,
      );
      return;
    }

    // ── Edit mode: no changes → just close ──────────────────────────────────
    if (widget.edit && !_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }

    setState(() => _isSaving = true);

    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) {
        throw Exception('Firm ID not found');
      }

      final id = widget.client?.id ?? const Uuid().v4();
      final name = _nameController.text.trim();
      final isOrganization = _selectedClientType == 'Organization';

      // Check for uniqueness (same name + same type + same firm)
      final db = AppDatabase.instance;
      Client? existing;
      try {
        existing =
            await (db.select(db.clients)
                  ..where(
                    (t) =>
                        t.firmId.equals(firmId) &
                        t.name.lower().equals(name.toLowerCase()) &
                        t.org.equals(isOrganization) &
                        t.rowDeleted.equals(false),
                  )
                  ..limit(1))
                .getSingleOrNull();
      } catch (e) {
        // If table doesn't exist or query fails, skip duplicate check
        // This can happen during initial app setup before sync
        debugPrint('Client duplicate check skipped: $e');
      }

      if (existing != null && existing.id != widget.client?.id) {
        if (mounted) {
          ToastService.show(
            'Same client name already exists',
            type: ToastType.error,
          );
          setState(() => _isSaving = false);
        }
        return;
      }

      // Permission Check
      final permission = await userPermission('clients');
      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;

      if (!mounted) return;

      SyncOp op;

      if (widget.edit) {
        // ── UPDATE flow ─────────────────────────────────────────────────────
        final bool canUpdate = permission.hasCanUpdate;
        final bool updateNeedsApproval = permission.hasUpdateNeedsApproval;

        if (isAdmin || (canUpdate && !updateNeedsApproval)) {
          // Direct update
          op = SyncOp(
            tableName: 'clients',
            type: SyncType.update,
            description: 'Updated client: $name',
            data: {
              'id': id,
              'name': name,
              'email': _emailController.text.isEmpty
                  ? null
                  : _emailController.text,
              'contact_number_1': _phoneController.text,
              'contact_number_2': _selectedClientType == 'Organization'
                  ? (_optionalPhoneController.text.isEmpty
                        ? null
                        : _optionalPhoneController.text)
                  : (_extraPhoneController.text.isEmpty
                        ? null
                        : _extraPhoneController.text),
              'address': _fullAddressController.text,
              'state': _selectedState,
              'pincode': _pincodeController.text,
              'org': _selectedClientType == 'Organization',
              'contact_person_name_for_org':
                  _selectedClientType == 'Organization'
                  ? _contactPersonController.text
                  : null,
              'contact_person_designation_for_org':
                  _selectedClientType == 'Organization'
                  ? (_contactPersonDesignationController.text.isEmpty
                        ? null
                        : _contactPersonDesignationController.text)
                  : null,
              'fathers_name':
                  _selectedClientType == 'Individual' &&
                      _selectedContactType == 'Father'
                  ? _extraContactNameController.text
                  : null,
              'spouse_name':
                  _selectedClientType == 'Individual' &&
                      _selectedContactType == 'Spouse'
                  ? _extraContactNameController.text
                  : null,
              'client_source': _selectedClientSource,
              'ref_firm_name': _refFirmNameController.text.isEmpty
                  ? null
                  : _refFirmNameController.text,
              'firm_contact_number': _firmContactNumberController.text.isEmpty
                  ? null
                  : _firmContactNumberController.text,
              'ref_firm_contact_person_name':
                  _refFirmContactPersonNameController.text.isEmpty
                  ? null
                  : _refFirmContactPersonNameController.text,
              'ref_firm_address': _refFirmAddressController.text.isEmpty
                  ? null
                  : _refFirmAddressController.text,
              'gst_number': _gstNumberValue,
              'ref_firm_email': _refFirmEmailController.text.isEmpty
                  ? null
                  : _refFirmEmailController.text,
              'firm_id': firmId,
            },
          );

          await LocalToCloud.syncData(
            context: context,
            ops: [op],
            onPop: () {
              ToastService.show(
                'Client updated successfully',
                type: ToastType.success,
              );
              widget.onCreated?.call();
            },
          );
        } else if (canUpdate && updateNeedsApproval) {
          // Send for approval
          final approvalId = const Uuid().v4();
          final oldName = widget.client?.name ?? name;

          op = SyncOp(
            tableName: 'global_approval',
            type: SyncType.insert,
            description: 'Sent client update request for approval: $oldName',
            data: {
              'id': approvalId,
              'description': 'Client Update Request: $oldName',
              'approval_type': 'Update',
              'status': 'Pending',
              'action_by': user!.id,
              'firm_id': firmId,
              'table_name': 'clients',
              'update_or_delete_row_id': id,
              'new_data': jsonEncode({
                'id': id,
                'name': name,
                'email': _emailController.text.isEmpty
                    ? null
                    : _emailController.text,
                'contact_number_1': _phoneController.text,
                'contact_number_2': _selectedClientType == 'Organization'
                    ? (_optionalPhoneController.text.isEmpty
                          ? null
                          : _optionalPhoneController.text)
                    : (_extraPhoneController.text.isEmpty
                          ? null
                          : _extraPhoneController.text),
                'address': _fullAddressController.text,
                'state': _selectedState,
                'pincode': _pincodeController.text,
                'org': _selectedClientType == 'Organization',
                'contact_person_name_for_org':
                    _selectedClientType == 'Organization'
                    ? _contactPersonController.text
                    : null,
                'contact_person_designation_for_org':
                    _selectedClientType == 'Organization'
                    ? (_contactPersonDesignationController.text.isEmpty
                          ? null
                          : _contactPersonDesignationController.text)
                    : null,
                'fathers_name':
                    _selectedClientType == 'Individual' &&
                        _selectedContactType == 'Father'
                    ? _extraContactNameController.text
                    : null,
                'spouse_name':
                    _selectedClientType == 'Individual' &&
                        _selectedContactType == 'Spouse'
                    ? _extraContactNameController.text
                    : null,
                'client_source': _selectedClientSource,
                'ref_firm_name': _refFirmNameController.text.isEmpty
                    ? null
                    : _refFirmNameController.text,
                'firm_contact_number': _firmContactNumberController.text.isEmpty
                    ? null
                    : _firmContactNumberController.text,
                'ref_firm_contact_person_name':
                    _refFirmContactPersonNameController.text.isEmpty
                    ? null
                    : _refFirmContactPersonNameController.text,
                'ref_firm_address': _refFirmAddressController.text.isEmpty
                    ? null
                    : _refFirmAddressController.text,
                'gst_number': _gstNumberValue,
                'ref_firm_email': _refFirmEmailController.text.isEmpty
                    ? null
                    : _refFirmEmailController.text,
                'firm_id': firmId,
              }),
              'old_data': jsonEncode({
                'id': widget.client?.id,
                'name': widget.client?.name,
                'email': widget.client?.email,
                'contact_number_1': widget.client?.contactNumber1,
                'contact_number_2': widget.client?.contactNumber2,
                'address': widget.client?.address,
                'state': widget.client?.state,
                'pincode': widget.client?.pincode,
                'org': widget.client?.org,
                'contact_person_name_for_org':
                    widget.client?.contactPersonNameForOrg,
                'contact_person_designation_for_org':
                    widget.client?.contactPersonDesignationForOrg,
                'fathers_name': widget.client?.fathersName,
                'spouse_name': widget.client?.spouseName,
                'client_source': widget.client?.clientSource,
                'ref_firm_name': widget.client?.refFirmName,
                'firm_contact_number': widget.client?.firmContactNumber,
                'ref_firm_contact_person_name':
                    widget.client?.refFirmContactPersonName,
                'ref_firm_address': widget.client?.refFirmAddress,
                'gst_number': widget.client?.gstNumber,
                'ref_firm_email': widget.client?.refFirmEmail,
              }),
            },
          );

          // Get recipients for notification
          final recipientIds = await getApprovalRecipients('clients');
          if (recipientIds.isNotEmpty) {
            final notificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Created approval notification for client update',
              data: {
                'id': const Uuid().v4(),
                'title': 'Client Update Request',
                'text':
                    'A request to update "$oldName" has been submitted by ${user.name ?? 'Employee'}.',
                'route_page': 'global_approval_phone',
                'send_to': jsonEncode(recipientIds),
              },
            );

            if (mounted) {
              await LocalToCloud.syncData(
                context: context,
                ops: [op, notificationOp],
                onPop: () {
                  ToastService.show(
                    'Update request sent for approval',
                    type: ToastType.success,
                  );
                  widget.onCreated?.call();
                },
              );
            }
            return; // Exit early as syncData is handled
          }

          if (mounted) {
            await LocalToCloud.syncData(
              context: context,
              ops: [op],
              onPop: () {
                ToastService.show(
                  'Update request sent for approval',
                  type: ToastType.success,
                );
                widget.onCreated?.call();
              },
            );
          }
        }
      } else {
        // ── INSERT flow ─────────────────────────────────────────────────────
        bool needsApproval = false;
        if (!isAdmin &&
            permission.hasCanCreate &&
            permission.hasCreateNeedsApproval) {
          needsApproval = true;
        }

        if (needsApproval) {
          final approvalId = const Uuid().v4();
          op = SyncOp(
            tableName: 'global_approval',
            type: SyncType.insert,
            description:
                'Sent new client registration request for approval: $name',
            data: {
              'id': approvalId,
              'description': 'New Client Registration Request: $name',
              'approval_type': 'Insert',
              'status': 'Pending',
              'action_by': user!.id,
              'firm_id': firmId,
              'table_name': 'clients',
              'new_data': jsonEncode({
                'id': id,
                'name': name,
                'email': _emailController.text.isEmpty
                    ? null
                    : _emailController.text,
                'contact_number_1': _phoneController.text,
                'contact_number_2': _selectedClientType == 'Organization'
                    ? (_optionalPhoneController.text.isEmpty
                          ? null
                          : _optionalPhoneController.text)
                    : (_extraPhoneController.text.isEmpty
                          ? null
                          : _extraPhoneController.text),
                'address': _fullAddressController.text,
                'state': _selectedState,
                'pincode': _pincodeController.text,
                'org': _selectedClientType == 'Organization',
                'contact_person_name_for_org':
                    _selectedClientType == 'Organization'
                    ? _contactPersonController.text
                    : null,
                'contact_person_designation_for_org':
                    _selectedClientType == 'Organization'
                    ? (_contactPersonDesignationController.text.isEmpty
                          ? null
                          : _contactPersonDesignationController.text)
                    : null,
                'fathers_name':
                    _selectedClientType == 'Individual' &&
                        _selectedContactType == 'Father'
                    ? _extraContactNameController.text
                    : null,
                'spouse_name':
                    _selectedClientType == 'Individual' &&
                        _selectedContactType == 'Spouse'
                    ? _extraContactNameController.text
                    : null,
                'client_source': _selectedClientSource,
                'ref_firm_name': _refFirmNameController.text.isEmpty
                    ? null
                    : _refFirmNameController.text,
                'firm_contact_number': _firmContactNumberController.text.isEmpty
                    ? null
                    : _firmContactNumberController.text,
                'ref_firm_contact_person_name':
                    _refFirmContactPersonNameController.text.isEmpty
                    ? null
                    : _refFirmContactPersonNameController.text,
                'ref_firm_address': _refFirmAddressController.text.isEmpty
                    ? null
                    : _refFirmAddressController.text,
                'gst_number': _gstNumberValue,
                'ref_firm_email': _refFirmEmailController.text.isEmpty
                    ? null
                    : _refFirmEmailController.text,
                'firm_id': firmId,
              }),
            },
          );

          // Get recipients for notification
          final recipientIds = await getApprovalRecipients('clients');
          if (recipientIds.isNotEmpty) {
            final notificationOp = SyncOp(
              tableName: 'notifications',
              type: SyncType.insert,
              description: 'Created approval notification for client',
              data: {
                'id': const Uuid().v4(),
                'title': 'New Client Registration Request',
                'text':
                    'A new registration request for "$name" has been initiated by ${user.name ?? 'Employee'}.',
                'route_page': 'global_approval_phone',
                'send_to': jsonEncode(recipientIds),
              },
            );
            // Pass both ops to syncData
            if (mounted) {
              await LocalToCloud.syncData(
                context: context,
                ops: [op, notificationOp],
                onPop: () {
                  ToastService.show(
                    'Approval request sent successfully',
                    type: ToastType.success,
                  );
                  widget.onCreated?.call();
                },
              );
            }
            return; // Exit early as syncData is handled
          }
        } else {
          op = SyncOp(
            tableName: 'clients',
            type: SyncType.insert,
            description: 'Created new client: $name',
            data: {
              'id': id,
              'name': name,
              'email': _emailController.text.isEmpty
                  ? null
                  : _emailController.text,
              'contact_number_1': _phoneController.text,
              'contact_number_2': _selectedClientType == 'Organization'
                  ? (_optionalPhoneController.text.isEmpty
                        ? null
                        : _optionalPhoneController.text)
                  : (_extraPhoneController.text.isEmpty
                        ? null
                        : _extraPhoneController.text),
              'address': _fullAddressController.text,
              'state': _selectedState,
              'pincode': _pincodeController.text,
              'org': _selectedClientType == 'Organization',
              'contact_person_name_for_org':
                  _selectedClientType == 'Organization'
                  ? _contactPersonController.text
                  : null,
              'contact_person_designation_for_org':
                  _selectedClientType == 'Organization'
                  ? (_contactPersonDesignationController.text.isEmpty
                        ? null
                        : _contactPersonDesignationController.text)
                  : null,
              'fathers_name':
                  _selectedClientType == 'Individual' &&
                      _selectedContactType == 'Father'
                  ? _extraContactNameController.text
                  : null,
              'spouse_name':
                  _selectedClientType == 'Individual' &&
                      _selectedContactType == 'Spouse'
                  ? _extraContactNameController.text
                  : null,
              'client_source': _selectedClientSource,
              'ref_firm_name': _refFirmNameController.text.isEmpty
                  ? null
                  : _refFirmNameController.text,
              'firm_contact_number': _firmContactNumberController.text.isEmpty
                  ? null
                  : _firmContactNumberController.text,
              'ref_firm_contact_person_name':
                  _refFirmContactPersonNameController.text.isEmpty
                  ? null
                  : _refFirmContactPersonNameController.text,
              'ref_firm_address': _refFirmAddressController.text.isEmpty
                  ? null
                  : _refFirmAddressController.text,
              'gst_number': _gstNumberValue,
              'ref_firm_email': _refFirmEmailController.text.isEmpty
                  ? null
                  : _refFirmEmailController.text,
              'firm_id': firmId,
            },
          );
        }

        if (!mounted) return;
        await LocalToCloud.syncData(
          context: context,
          ops: [op],
          onPop: () {
            ToastService.show(
              needsApproval
                  ? 'Approval request sent successfully'
                  : 'Client added successfully',
              type: ToastType.success,
            );
            widget.onCreated?.call();
          },
        );
      }
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to save client: $e', type: ToastType.error);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }
}
