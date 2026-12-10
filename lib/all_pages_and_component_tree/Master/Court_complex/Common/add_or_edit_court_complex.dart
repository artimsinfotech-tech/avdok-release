import 'dart:async';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/Constants/states.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../database/database.dart';
import '../../../../services/district_service.dart';

class AddOrEditCourtComplex extends StatefulWidget {
  final VoidCallback? onCreated;

  /// Existing complex passed in edit mode as a raw Supabase row — the
  /// `court_complex` table is no longer mirrored in local Drift (schema
  /// v124), so callers hand over the map they fetched via
  /// [SupabaseRefFetchService]. Saving stays disabled (centrally managed).
  final Map<String, dynamic>? courtComplex;
  final bool edit;

  const AddOrEditCourtComplex({
    super.key,
    this.onCreated,
    this.courtComplex,
    this.edit = false,
  });

  @override
  State<AddOrEditCourtComplex> createState() => _AddOrEditCourtComplexState();
}

class _AddOrEditCourtComplexState extends State<AddOrEditCourtComplex> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  String? _selectedDistrictId;
  String? _selectedState;
  final bool _isSaving = false;
  List<District> _districts = [];
  bool _isLoadingDistricts = true;
  final int _districtDropdownVersion = 0;
  StreamSubscription<List<District>>? _districtsSubscription;

  @override
  void initState() {
    super.initState();
    _subscribeToDistricts();
    if (widget.edit && widget.courtComplex != null) {
      _nameController.text =
          widget.courtComplex!['court_complex_name']?.toString() ?? '';
      _selectedDistrictId = widget.courtComplex!['district_id']?.toString();
      _selectedState = widget.courtComplex!['state_name']?.toString();
    }
  }

  void _subscribeToDistricts() {
    _districtsSubscription?.cancel();
    _districtsSubscription = DistrictService.streamDistricts().listen(
      (districts) {
        if (mounted) {
          setState(() {
            _districts = districts;
            _isLoadingDistricts = false;
          });
        }
      },
      onError: (e) {
        if (mounted) {
          setState(() {
            _isLoadingDistricts = false;
          });
        }
      },
    );
  }

  List<District> get _filteredDistricts {
    if (_selectedState == null || _selectedState!.isEmpty) {
      return [];
    }
    return _districts.where((d) => d.state == _selectedState).toList();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _districtsSubscription?.cancel();
    super.dispose();
  }

  bool _checkHasChanges() {
    Map<String, dynamic>? existingRow;
    if (widget.edit) existingRow = widget.courtComplex;
    final initialName = existingRow?['court_complex_name']?.toString() ?? '';
    final initialDistrictId = existingRow?['district_id']?.toString();
    final initialState = existingRow?['state_name']?.toString();

    if (_nameController.text.trim() != initialName) return true;
    if (_selectedDistrictId != initialDistrictId) return true;
    if (_selectedState != initialState) return true;

    return false;
  }

  Future<void> _handleSave() async {
    ToastService.show(
      'Court complexes are centrally managed and cannot be added or edited',
      type: ToastType.error,
    );
    return;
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
              'Are you sure you want to discard this court complex? All entered data will be lost.',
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
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: colorScheme.primary.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            widget.edit
                                ? Icons.edit_location_alt_outlined
                                : Icons.add_location_alt_outlined,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          widget.edit
                              ? 'Edit Court Complex'
                              : 'New Court Complex',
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
                              'Are you sure you want to discard this court complex? All entered data will be lost.',
                          confirmText: 'Discard',
                          isDestructive: true,
                          icon: Icons.delete_outline_rounded,
                          onConfirm: () => Navigator.pop(context),
                        );
                      },
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),

              // Form
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CustomDropdown<String>(
                          value: _selectedState,
                          title: 'State',
                          hintText: 'Select State',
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
                              // Clear district selection when state changes
                              _selectedDistrictId = null;
                            });
                          },
                        ),
                        const SizedBox(height: 16),
                        _isLoadingDistricts
                            ? const Center(child: CircularProgressIndicator())
                            : GestureDetector(
                                onTap: _selectedState == null
                                    ? () {
                                        ToastService.show(
                                          'Please select state in order to select district',
                                          type: ToastType.error,
                                        );
                                      }
                                    : null,
                                child: AbsorbPointer(
                                  absorbing: _selectedState == null,
                                  child: CustomDropdown<String>(
                                    key: ValueKey(
                                      '${_selectedDistrictId}_${_selectedState}_$_districtDropdownVersion',
                                    ),
                                    value: _selectedDistrictId,
                                    title: 'District',
                                    hintText: _selectedState == null
                                        ? 'Select State First'
                                        : (_filteredDistricts.isEmpty
                                              ? 'No districts available'
                                              : 'Select District'),
                                    isRequired: true,
                                    items: _filteredDistricts.map((district) {
                                      return DropdownMenuItem<String>(
                                        value: district.id,
                                        child: Text(
                                          district.districtName ?? '',
                                        ),
                                      );
                                    }).toList(),
                                    onChanged: (value) {
                                      setState(() {
                                        _selectedDistrictId = value;
                                      });
                                    },
                                  ),
                                ),
                              ),
                        const SizedBox(height: 16),
                        CustomTextField(
                          controller: _nameController,
                          title: 'Court Complex Name',
                          hintText: 'Enter court complex name',
                          isRequired: true,
                          capitalization: TextCapitalization.words,
                          onChanged: (_) => setState(() {}),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Action Buttons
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
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            widget.edit
                                ? 'Update Court Complex'
                                : 'Add Court Complex',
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
