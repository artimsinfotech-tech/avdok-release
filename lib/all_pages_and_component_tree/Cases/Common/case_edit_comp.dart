import 'dart:convert';
import 'dart:io';
import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../services/supabase_storage_service.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/widgets/pdf_viewer.dart';
import '../../Master/Clients/Common/add_or_edit_client.dart';
import 'package:avdok/services/subscription_guard.dart';

enum CaseEditFieldType { dropdown, date, text, file }

class CaseEditFieldConfig {
  final String fieldName;
  final String label;
  final CaseEditFieldType type;
  final List<DropdownMenuItem<String>>? dropdownItems;
  final String? hintText;
  final IconData? icon;
  final bool readOnly;
  final bool required;
  final bool Function(Map<String, dynamic> currentValues)? isVisible;
  final void Function(Map<String, dynamic> currentValues)? onHidden;

  /// When [isVisible] turns false, also clear the field's value so a stale
  /// hidden selection is saved as empty instead of lingering (dropdown and
  /// text fields only).
  final bool clearWhenHidden;
  final String?
  extraInfo; // For displaying additional info beside label (e.g., date)
  final int? minLength;
  final int? maxLength;
  final bool isUpperCaseAlphanumeric;
  final bool isUpperCase;
  final bool isOnlyNumber;
  final bool isNumberWithSlash;

  /// Dynamic dropdown items builder that depends on current values.
  /// Used for cascading dropdowns (e.g., district depends on state).
  /// When current values change, this is re-evaluated to reload items.
  final Future<List<DropdownMenuItem<String>>> Function(
    Map<String, dynamic> currentValues,
  )?
  dynamicItemsBuilder;

  /// Dynamic dropdown items stream that depends on current values.
  /// Used for cascading dropdowns with real-time updates (watch-based).
  /// When current values change, a new stream is created and listened to.
  final Stream<List<DropdownMenuItem<String>>> Function(
    Map<String, dynamic> currentValues,
  )?
  dynamicItemsStream;

  /// Dropdown menu max height (default 400).
  /// Applied as a soft cap on the menu's BoxConstraints maxHeight.
  final double menuMaxHeight;

  // ── Add New Button properties (for dropdown type only) ──
  final bool showAddButton;
  final String? addButtonText;
  final IconData? addButtonIcon;
  final VoidCallback? onAddPressed;

  // ── Search properties (for dropdown type only) ──
  final bool showSearch;
  final String searchHintText;

  const CaseEditFieldConfig({
    required this.fieldName,
    required this.label,
    required this.type,
    this.dropdownItems,
    this.hintText,
    this.icon,
    this.readOnly = false,
    this.required = false,
    this.isVisible,
    this.onHidden,
    this.clearWhenHidden = false,
    this.extraInfo,
    this.minLength,
    this.maxLength,
    this.isUpperCaseAlphanumeric = false,
    this.isUpperCase = false,
    this.isOnlyNumber = false,
    this.isNumberWithSlash = false,
    this.dynamicItemsBuilder,
    this.dynamicItemsStream,
    this.menuMaxHeight = 400,
    this.showAddButton = false,
    this.addButtonText,
    this.addButtonIcon,
    this.onAddPressed,
    this.showSearch = false,
    this.searchHintText = 'Search...',
  });
}

class CaseEditDialog {
  static String? _formatDate(DateTime? date) {
    if (date == null) return null;
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  static DateTime? _parseDate(String dateString) {
    if (dateString.isEmpty) return null;
    final parts = dateString.split('/');
    if (parts.length == 3) {
      return DateTime(
        int.parse(parts[2]),
        int.parse(parts[1]),
        int.parse(parts[0]),
      );
    }
    return null;
  }

  /// Check if a case has any hearing dates
  static Future<bool> _caseHasHearingDates(String caseId) async {
    try {
      final db = AppDatabase.instance;
      final hearings =
          await (db.select(db.hearingDates)
                ..where((h) => h.caseId.equals(caseId))
                ..limit(1))
              .get();
      return hearings.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Widget _buildFilePicker({
    required String title,
    required String? fileName,
    required VoidCallback onTap,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    bool isLoading = false,
    bool isRequired = false,
    VoidCallback? onRemove,
    VoidCallback? onView,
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
            children: [
              if (isRequired)
                const TextSpan(
                  text: ' *',
                  style: TextStyle(color: Colors.red),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        StatefulBuilder(
          builder: (context, setHoverState) {
            return MouseRegion(
              cursor: isLoading
                  ? SystemMouseCursors.basic
                  : SystemMouseCursors.click,
              hitTestBehavior: HitTestBehavior.opaque,
              onEnter: (_) =>
                  !isLoading ? setHoverState(() => isHovered = true) : null,
              onExit: (_) =>
                  !isLoading ? setHoverState(() => isHovered = false) : null,
              child: GestureDetector(
                onTap: isLoading ? null : onTap,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  height: AppBreakpoints.isCompact(context) ? 40 : 35,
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
                        if (onView != null)
                          TextButton(
                            onPressed: onView,
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                            ),
                            child: Text(
                              'View',
                              style: textTheme.labelSmall?.copyWith(
                                color: colorScheme.primary,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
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
                        else if (onView == null)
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

  static void _showLocalFilePreview({
    required BuildContext context,
    Uint8List? fileBytes,
    String? filePath,
    required String fileName,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    // Show the PDF viewer dialog with bytes or file path
    showDialog(
      context: context,
      builder: (dialogContext) {
        return PdfViewerWidget(
          pdfUrl: filePath,
          pdfBytes: fileBytes,
          title: fileName,
        );
      },
    );
  }

  static void show({
    required BuildContext context,
    required Case caseItem,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required List<CaseEditFieldConfig> fields,
    Map<String, dynamic>? initialValues,
    Map<String, dynamic>? presetValues,
    required String dialogTitle,
    required VoidCallback onSave,
    VoidCallback? onFileView,
    IconData? headerIcon,
  }) async {
    // Check if case has hearing dates
    final hasHearingDates = await _caseHasHearingDates(caseItem.id);

    // Check if context is still valid after async operation
    if (!context.mounted) return;

    // Filter out "last_hearing_summary" field if case has no hearing dates
    final effectiveFields = fields.where((field) {
      if (field.fieldName == 'last_hearing_summary' && !hasHearingDates) {
        return false;
      }
      return true;
    }).toList();

    // Initialize controllers and state based on field configuration
    final Map<String, TextEditingController> textControllers = {};
    final Map<String, String?> dropdownValues = {};
    final Map<String, String?> fileNames = {};
    final Map<String, String?> filePaths = {};
    final Map<String, Uint8List?> fileBytes = {};
    final Map<String, bool> isPickingFile = {};
    final Map<String, bool> fileRemoved = {};

    // Dynamic dropdown items state (for cascading dropdowns)
    final Map<String, List<DropdownMenuItem<String>>> dynamicDropdownItems = {};
    final Map<String, bool> isLoadingDynamicItems = {};
    final Map<String, String> dynamicItemsLoadedForKey = {};
    // Stream-based dynamic dropdown items (for real-time watch updates)
    final Map<String, Stream<List<DropdownMenuItem<String>>>>
    dynamicItemStreams = {};
    final Map<String, List<DropdownMenuItem<String>>?> streamDropdownItems = {};
    final Map<String, bool> isStreamingLoading = {};

    for (final field in effectiveFields) {
      final initialValue = initialValues?[field.fieldName];
      switch (field.type) {
        case CaseEditFieldType.dropdown:
          dropdownValues[field.fieldName] = initialValue as String?;
          break;
        case CaseEditFieldType.date:
          textControllers[field.fieldName] = TextEditingController(
            text: _formatDate(initialValue as DateTime?),
          );
          break;
        case CaseEditFieldType.text:
          textControllers[field.fieldName] = TextEditingController(
            text: initialValue?.toString() ?? '',
          );
          break;
        case CaseEditFieldType.file:
          fileNames[field.fieldName] = null;
          filePaths[field.fieldName] = null;
          fileBytes[field.fieldName] = null;
          isPickingFile[field.fieldName] = false;
          fileRemoved[field.fieldName] = false;
          break;
      }
    }

    // Apply preset values: override UI controls with preset values
    // WITHOUT affecting initialValues (which is used for change detection)
    if (presetValues != null) {
      for (final entry in presetValues.entries) {
        final field = effectiveFields
            .where((f) => f.fieldName == entry.key)
            .firstOrNull;
        if (field == null) continue;
        switch (field.type) {
          case CaseEditFieldType.dropdown:
            dropdownValues[entry.key] = entry.value as String?;
            break;
          case CaseEditFieldType.date:
            final controller = textControllers[entry.key];
            if (controller != null) {
              controller.text = _formatDate(entry.value as DateTime?) ?? '';
            }
            break;
          case CaseEditFieldType.text:
            final controller = textControllers[entry.key];
            if (controller != null) {
              controller.text = entry.value?.toString() ?? '';
            }
            break;
          case CaseEditFieldType.file:
            // Files cannot be preset
            break;
        }
      }
    }

    bool isSaving = false;

    final isCompact = AppBreakpoints.isCompact(context);

    bool checkHasChanges() {
      for (final field in effectiveFields) {
        final initialValue = initialValues?[field.fieldName];
        switch (field.type) {
          case CaseEditFieldType.dropdown:
            if (dropdownValues[field.fieldName] != initialValue) {
              return true;
            }
            break;
          case CaseEditFieldType.date:
            final controller = textControllers[field.fieldName];
            if (controller != null) {
              final newDate = _parseDate(controller.text);
              final oldDate = initialValue as DateTime?;
              if (newDate != null &&
                  (oldDate == null || !DateUtils.isSameDay(newDate, oldDate))) {
                return true;
              }
              if (newDate == null && oldDate != null) {
                return true;
              }
            }
            break;
          case CaseEditFieldType.text:
            final controller = textControllers[field.fieldName];
            if (controller != null &&
                controller.text.trim() != (initialValue?.toString() ?? '')) {
              return true;
            }
            break;
          case CaseEditFieldType.file:
            if (fileNames[field.fieldName] != null ||
                fileRemoved[field.fieldName] == true) {
              return true;
            }
            break;
        }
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

    Widget buildEditContent() {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> pickFile(String fieldName) async {
            setDialogState(() => isPickingFile[fieldName] = true);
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

              if (!context.mounted) return;
              setDialogState(() {
                fileNames[fieldName] = selectedFile.name;
                filePaths[fieldName] = selectedFile.path;
                fileBytes[fieldName] = selectedFile.bytes;
                fileRemoved[fieldName] = false;
              });
            } finally {
              if (context.mounted) {
                setDialogState(() => isPickingFile[fieldName] = false);
              }
            }
          }

          void removeFile(String fieldName) {
            setDialogState(() {
              fileNames[fieldName] = null;
              filePaths[fieldName] = null;
              fileBytes[fieldName] = null;
              fileRemoved[fieldName] = true;
            });
          }

          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, result) {
              if (didPop) return;
              handleClose(context);
            },
            child: SafeArea(
              child: Container(
                width: isCompact ? double.infinity : 500,
                constraints: BoxConstraints(
                  maxWidth: isCompact ? double.infinity : 500,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surface,
                  borderRadius: !isCompact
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
                          Expanded(
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: colorScheme.primary.withValues(
                                      alpha: 0.1,
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Icon(
                                    headerIcon ?? Icons.edit_outlined,
                                    color: colorScheme.primary,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    dialogTitle,
                                    style: textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => handleClose(context),
                            icon: const Icon(Icons.close_rounded),
                            tooltip: 'Close',
                          ),
                        ],
                      ),
                    ),

                    // Content
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: StatefulBuilder(
                          builder: (context, setFieldState) {
                            // Track current values for conditional visibility
                            Map<String, dynamic> getCurrentValues() {
                              final values = <String, dynamic>{};
                              for (final field in effectiveFields) {
                                switch (field.type) {
                                  case CaseEditFieldType.dropdown:
                                    values[field.fieldName] =
                                        dropdownValues[field.fieldName];
                                    break;
                                  case CaseEditFieldType.date:
                                    values[field.fieldName] = _parseDate(
                                      textControllers[field.fieldName]?.text ??
                                          '',
                                    );
                                    break;
                                  case CaseEditFieldType.text:
                                    values[field.fieldName] =
                                        textControllers[field.fieldName]
                                            ?.text ??
                                        '';
                                    break;
                                  case CaseEditFieldType.file:
                                    values[field.fieldName] =
                                        fileNames[field.fieldName];
                                    break;
                                }
                              }
                              return values;
                            }

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: effectiveFields.expand((field) {
                                // Check visibility
                                if (field.isVisible != null) {
                                  final currentValues = getCurrentValues();
                                  if (!field.isVisible!(currentValues)) {
                                    // Field is hidden - clear its value if needed
                                    if (field.clearWhenHidden) {
                                      if (field.type ==
                                          CaseEditFieldType.dropdown) {
                                        dropdownValues[field.fieldName] = null;
                                      } else if (field.type ==
                                          CaseEditFieldType.text) {
                                        textControllers[field.fieldName]
                                            ?.clear();
                                      }
                                    }
                                    if (field.onHidden != null) {
                                      field.onHidden!(currentValues);
                                    }
                                    return <Widget>[];
                                  }
                                }

                                final initialValue =
                                    initialValues?[field.fieldName];
                                switch (field.type) {
                                  case CaseEditFieldType.dropdown:
                                    // ── Stream-based dynamic dropdown (real-time) ──
                                    if (field.dynamicItemsStream != null) {
                                      final currentVals = getCurrentValues();
                                      // Build a dependency key to detect when
                                      // dependent values change
                                      final depKey = effectiveFields
                                          .where(
                                            (f) =>
                                                f.fieldName !=
                                                    field.fieldName &&
                                                f.type ==
                                                    CaseEditFieldType.dropdown,
                                          )
                                          .map(
                                            (f) =>
                                                '${f.fieldName}=${currentVals[f.fieldName] ?? ''}',
                                          )
                                          .join('|');

                                      // Create a new stream when dependencies change
                                      if (dynamicItemsLoadedForKey[field
                                              .fieldName] !=
                                          depKey) {
                                        dynamicItemStreams[field.fieldName] =
                                            field.dynamicItemsStream!(
                                              currentVals,
                                            );
                                        dynamicItemsLoadedForKey[field
                                                .fieldName] =
                                            depKey;
                                        isStreamingLoading[field.fieldName] =
                                            true;
                                        streamDropdownItems[field.fieldName] =
                                            null;
                                      }

                                      final stream =
                                          dynamicItemStreams[field.fieldName];
                                      if (stream == null) {
                                        return <Widget>[];
                                      }

                                      final existingItems =
                                          streamDropdownItems[field
                                              .fieldName] ??
                                          [];

                                      return <Widget>[
                                        StreamBuilder<
                                          List<DropdownMenuItem<String>>
                                        >(
                                          stream: stream,
                                          initialData: existingItems,
                                          builder: (ctx, snapshot) {
                                            if (snapshot.hasData) {
                                              final items = snapshot.data!;
                                              // Update cache
                                              streamDropdownItems[field
                                                      .fieldName] =
                                                  items;
                                              isStreamingLoading[field
                                                      .fieldName] =
                                                  false;

                                              // Ensure the current value from caseData is in the items list
                                              final currentValue =
                                                  currentVals[field.fieldName];
                                              if (currentValue != null &&
                                                  currentValue.isNotEmpty) {
                                                final hasValue = items.any(
                                                  (item) =>
                                                      item.value ==
                                                      currentValue,
                                                );
                                                if (!hasValue) {
                                                  // Add the current value to items if it's not there
                                                  items.add(
                                                    DropdownMenuItem<String>(
                                                      value: currentValue,
                                                      child: Text(
                                                        currentValue,
                                                        style: Theme.of(
                                                          context,
                                                        ).textTheme.bodyMedium,
                                                      ),
                                                    ),
                                                  );
                                                }
                                              }

                                              // Clear value if no longer valid
                                              if (dropdownValues[field
                                                          .fieldName] !=
                                                      null &&
                                                  !items.any(
                                                    (item) =>
                                                        item.value ==
                                                        dropdownValues[field
                                                            .fieldName],
                                                  )) {
                                                dropdownValues[field
                                                        .fieldName] =
                                                    null;
                                              }
                                            }

                                            final displayItems =
                                                snapshot.data ?? existingItems;
                                            final loading =
                                                snapshot.connectionState ==
                                                ConnectionState.waiting;

                                            return CustomDropdown<String>(
                                              value:
                                                  dropdownValues[field
                                                      .fieldName],
                                              title: field.label,
                                              hintText: loading
                                                  ? 'Loading...'
                                                  : (field.hintText ??
                                                        'Select'),
                                              items: displayItems,
                                              onChanged: loading
                                                  ? null
                                                  : (val) {
                                                      setDialogState(
                                                        () =>
                                                            dropdownValues[field
                                                                    .fieldName] =
                                                                val,
                                                      );
                                                      setFieldState(() {});
                                                    },
                                              isRequired: field.required,
                                              showSearch: field.showSearch,
                                              searchHintText:
                                                  field.searchHintText,
                                              readOnly:
                                                  loading || field.readOnly,
                                              menuMaxHeight:
                                                  field.menuMaxHeight,
                                              showAddButton:
                                                  !loading &&
                                                  field.showAddButton,
                                              addButtonText:
                                                  field.addButtonText ??
                                                  'Add New',
                                              addButtonIcon:
                                                  field.addButtonIcon,
                                              onAddPressed: loading
                                                  ? null
                                                  : field.onAddPressed,
                                            );
                                          },
                                        ),
                                        const SizedBox(height: 16),
                                      ];
                                    }

                                    // ── Future-based dynamic dropdown ──
                                    if (field.dynamicItemsBuilder != null) {
                                      final currentVals = getCurrentValues();
                                      // Build a dependency key to detect when
                                      // dependent values change
                                      final depKey = effectiveFields
                                          .where(
                                            (f) =>
                                                f.fieldName !=
                                                    field.fieldName &&
                                                f.type ==
                                                    CaseEditFieldType.dropdown,
                                          )
                                          .map(
                                            (f) =>
                                                '${f.fieldName}=${currentVals[f.fieldName] ?? ''}',
                                          )
                                          .join('|');

                                      // Schedule reload if dependency changed
                                      if (dynamicItemsLoadedForKey[field
                                                  .fieldName] !=
                                              depKey &&
                                          (isLoadingDynamicItems[field
                                                      .fieldName] !=
                                                  true ||
                                              dynamicDropdownItems[field
                                                      .fieldName] ==
                                                  null)) {
                                        // Use post-frame callback to avoid
                                        // build-during-build issues
                                        WidgetsBinding.instance
                                            .addPostFrameCallback((_) async {
                                              if (!context.mounted) return;
                                              setFieldState(
                                                () =>
                                                    isLoadingDynamicItems[field
                                                            .fieldName] =
                                                        true,
                                              );
                                              try {
                                                final items =
                                                    await field
                                                        .dynamicItemsBuilder!(
                                                      currentVals,
                                                    );
                                                if (!context.mounted) return;
                                                setFieldState(() {
                                                  dynamicDropdownItems[field
                                                          .fieldName] =
                                                      items;
                                                  dynamicItemsLoadedForKey[field
                                                          .fieldName] =
                                                      depKey;
                                                  isLoadingDynamicItems[field
                                                          .fieldName] =
                                                      false;
                                                  // Clear value if no longer valid
                                                  if (dropdownValues[field
                                                              .fieldName] !=
                                                          null &&
                                                      !items.any(
                                                        (item) =>
                                                            item.value ==
                                                            dropdownValues[field
                                                                .fieldName],
                                                      )) {
                                                    dropdownValues[field
                                                            .fieldName] =
                                                        null;
                                                  }
                                                });
                                                setDialogState(() {});
                                              } catch (_) {
                                                if (!context.mounted) return;
                                                setFieldState(() {
                                                  dynamicDropdownItems[field
                                                          .fieldName] =
                                                      [];
                                                  dynamicItemsLoadedForKey[field
                                                          .fieldName] =
                                                      depKey;
                                                  isLoadingDynamicItems[field
                                                          .fieldName] =
                                                      false;
                                                });
                                              }
                                            });
                                      }

                                      final items =
                                          dynamicDropdownItems[field
                                              .fieldName] ??
                                          [];
                                      final isLoading =
                                          isLoadingDynamicItems[field
                                              .fieldName] ==
                                          true;

                                      return <Widget>[
                                        CustomDropdown<String>(
                                          value:
                                              dropdownValues[field.fieldName],
                                          title: field.label,
                                          hintText: isLoading
                                              ? 'Loading...'
                                              : (field.hintText ?? 'Select'),
                                          items: items,
                                          onChanged: isLoading
                                              ? null
                                              : (val) {
                                                  setDialogState(
                                                    () =>
                                                        dropdownValues[field
                                                                .fieldName] =
                                                            val,
                                                  );
                                                  setFieldState(() {});
                                                },
                                          isRequired: field.required,
                                          showSearch: field.showSearch,
                                          searchHintText: field.searchHintText,
                                          readOnly: field.readOnly || isLoading,
                                          menuMaxHeight: field.menuMaxHeight,
                                          showAddButton:
                                              !isLoading && field.showAddButton,
                                          addButtonText:
                                              field.addButtonText ?? 'Add New',
                                          addButtonIcon: field.addButtonIcon,
                                          onAddPressed: isLoading
                                              ? null
                                              : field.onAddPressed,
                                        ),
                                        const SizedBox(height: 16),
                                      ];
                                    }

                                    // Static dropdown (original behavior)
                                    return <Widget>[
                                      CustomDropdown<String>(
                                        value: dropdownValues[field.fieldName],
                                        title: field.label,
                                        hintText: field.hintText ?? 'Select',
                                        items: field.dropdownItems ?? [],
                                        onChanged: (val) {
                                          setDialogState(
                                            () =>
                                                dropdownValues[field
                                                        .fieldName] =
                                                    val,
                                          );
                                          setFieldState(() {});
                                        },
                                        isRequired: field.required,
                                        showSearch: field.showSearch,
                                        searchHintText: field.searchHintText,
                                        readOnly: field.readOnly,
                                        menuMaxHeight: field.menuMaxHeight,
                                        showAddButton: field.showAddButton,
                                        addButtonText:
                                            field.addButtonText ?? 'Add New',
                                        addButtonIcon: field.addButtonIcon,
                                        onAddPressed: field.onAddPressed,
                                      ),
                                      const SizedBox(height: 16),
                                    ];
                                  case CaseEditFieldType.date:
                                    final controller =
                                        textControllers[field.fieldName]!;
                                    return <Widget>[
                                      CustomTextField(
                                        controller: controller,
                                        hintText:
                                            field.hintText ?? 'DD/MM/YYYY',
                                        title: field.label,
                                        readOnly: true,
                                        showTrailingIcon: true,
                                        trailingIcon:
                                            field.icon ??
                                            Icons.calendar_month_rounded,
                                        onTap: () async {
                                          final now = DateTime.now();
                                          DateTime initialDate =
                                              initialValue as DateTime? ?? now;

                                          // For decision date: firstDate = last hearing date, lastDate = today
                                          // For case_filling_date: firstDate = DateTime(1900), lastDate = first hearing date (if any)
                                          DateTime firstDate = DateTime(1900);
                                          DateTime lastDate = now;
                                          if (field.fieldName ==
                                              'decision_date') {
                                            try {
                                              final db = AppDatabase.instance;
                                              final lastHearing =
                                                  await (db.select(
                                                          db.hearingDates,
                                                        )
                                                        ..where(
                                                          (h) =>
                                                              h.caseId.equals(
                                                                caseItem.id,
                                                              ),
                                                        )
                                                        ..orderBy([
                                                          (h) =>
                                                              OrderingTerm.desc(
                                                                h.date,
                                                              ),
                                                        ])
                                                        ..limit(1))
                                                      .get();
                                              if (lastHearing.isNotEmpty &&
                                                  lastHearing.first.date !=
                                                      null) {
                                                firstDate =
                                                    lastHearing.first.date!;
                                              }
                                            } catch (_) {
                                              // If query fails, fallback to DateTime(1900) as firstDate
                                            }
                                          } else if (field.fieldName ==
                                              'case_filling_date') {
                                            try {
                                              final db = AppDatabase.instance;
                                              final firstHearing =
                                                  await (db.select(
                                                          db.hearingDates,
                                                        )
                                                        ..where(
                                                          (h) =>
                                                              h.caseId.equals(
                                                                caseItem.id,
                                                              ),
                                                        )
                                                        ..orderBy([
                                                          (h) =>
                                                              OrderingTerm.asc(
                                                                h.date,
                                                              ),
                                                        ])
                                                        ..limit(1))
                                                      .get();
                                              if (firstHearing.isNotEmpty &&
                                                  firstHearing.first.date !=
                                                      null) {
                                                lastDate =
                                                    firstHearing.first.date!;
                                              }
                                            } catch (_) {
                                              // If query fails, fallback to now as lastDate
                                            }
                                          }

                                          // Clamp initialDate to valid range [firstDate, lastDate]
                                          if (initialDate.isAfter(lastDate)) {
                                            initialDate = lastDate;
                                          }
                                          if (initialDate.isBefore(firstDate)) {
                                            initialDate = firstDate;
                                          }

                                          if (!context.mounted) return;
                                          final DateTime? picked =
                                              await showDatePicker(
                                                context: context,
                                                initialDate: initialDate,
                                                firstDate: firstDate,
                                                lastDate: lastDate,
                                                builder: (context, child) {
                                                  return Theme(
                                                    data: Theme.of(context)
                                                        .copyWith(
                                                          colorScheme:
                                                              colorScheme,
                                                        ),
                                                    child: child!,
                                                  );
                                                },
                                              );
                                          if (picked != null) {
                                            setDialogState(() {
                                              controller.text =
                                                  '${picked.day.toString().padLeft(2, '0')}/${picked.month.toString().padLeft(2, '0')}/${picked.year}';
                                            });
                                            setFieldState(() {});
                                          }
                                        },
                                        isRequired: field.required,
                                      ),
                                      const SizedBox(height: 16),
                                    ];
                                  case CaseEditFieldType.text:
                                    final controller =
                                        textControllers[field.fieldName]!;
                                    final isSummaryField = field.label.contains(
                                      'Summary',
                                    );

                                    // Build the title widget - if extraInfo exists, show it beside the label
                                    Widget? titleWidget;
                                    if (field.extraInfo != null) {
                                      titleWidget = Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            field.label,
                                            style: textTheme.bodySmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.bold,
                                                  color: colorScheme.onSurface
                                                      .withValues(alpha: 0.7),
                                                ),
                                          ),
                                          if (field.required)
                                            const Text(
                                              ' *',
                                              style: TextStyle(
                                                color: Colors.red,
                                              ),
                                            ),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: colorScheme
                                                  .primaryContainer
                                                  .withValues(alpha: 0.3),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              field.extraInfo!,
                                              style: textTheme.labelSmall
                                                  ?.copyWith(
                                                    color: colorScheme.primary,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      );
                                    }

                                    return <Widget>[
                                      Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          if (titleWidget != null) ...[
                                            titleWidget,
                                            const SizedBox(height: 6),
                                          ],
                                          CustomTextField(
                                            controller: controller,
                                            hintText: field.hintText ?? '',
                                            title: titleWidget == null
                                                ? field.label
                                                : null,
                                            isRequired: titleWidget == null
                                                ? field.required
                                                : false,
                                            minLines: isSummaryField ? 3 : null,
                                            maxLines: isSummaryField ? 5 : null,
                                            onChanged: (_) {
                                              setDialogState(() {});
                                              setFieldState(() {});
                                            },
                                            minLength: field.minLength,
                                            maxLength: field.maxLength,
                                            isUpperCaseAlphanumeric:
                                                field.isUpperCaseAlphanumeric,
                                            isUpperCase: field.isUpperCase,
                                            isOnlyNumber: field.isOnlyNumber,
                                            isNumberWithSlash:
                                                field.isNumberWithSlash,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 16),
                                    ];
                                  case CaseEditFieldType.file:
                                    final existingFile =
                                        caseItem.finalOrderJudgementFile;
                                    final hasExistingFile =
                                        existingFile != null &&
                                        existingFile.isNotEmpty;
                                    final isRemoved =
                                        fileRemoved[field.fieldName] == true;
                                    return <Widget>[
                                      _buildFilePicker(
                                        title: field.label,
                                        fileName: isRemoved
                                            ? null
                                            : (fileNames[field.fieldName] ??
                                                  (hasExistingFile
                                                      ? 'Already uploaded file'
                                                      : null)),
                                        onTap: () => pickFile(field.fieldName),
                                        onView:
                                            (!isRemoved &&
                                                (fileNames[field.fieldName] !=
                                                        null ||
                                                    hasExistingFile))
                                            ? () {
                                                // If new file uploaded locally, view it from local state
                                                if (fileNames[field
                                                        .fieldName] !=
                                                    null) {
                                                  if (kIsWeb &&
                                                      fileBytes[field
                                                              .fieldName] !=
                                                          null) {
                                                    // For web: show the file from bytes
                                                    _showLocalFilePreview(
                                                      context: context,
                                                      fileBytes:
                                                          fileBytes[field
                                                              .fieldName]!,
                                                      fileName:
                                                          fileNames[field
                                                              .fieldName]!,
                                                      colorScheme: colorScheme,
                                                      textTheme: textTheme,
                                                    );
                                                  } else if (!kIsWeb &&
                                                      filePaths[field
                                                              .fieldName] !=
                                                          null) {
                                                    // For native: show the file from path
                                                    _showLocalFilePreview(
                                                      context: context,
                                                      filePath:
                                                          filePaths[field
                                                              .fieldName]!,
                                                      fileName:
                                                          fileNames[field
                                                              .fieldName]!,
                                                      colorScheme: colorScheme,
                                                      textTheme: textTheme,
                                                    );
                                                  }
                                                } else if (hasExistingFile) {
                                                  // Otherwise show the existing server file
                                                  onFileView?.call();
                                                }
                                              }
                                            : null,
                                        onRemove:
                                            (fileNames[field.fieldName] !=
                                                    null ||
                                                hasExistingFile)
                                            ? () => removeFile(field.fieldName)
                                            : null,
                                        colorScheme: colorScheme,
                                        textTheme: textTheme,
                                        isLoading:
                                            isPickingFile[field.fieldName] ??
                                            false,
                                        isRequired: field.required,
                                      ),
                                      const SizedBox(height: 16),
                                    ];
                                }
                              }).toList(),
                            );
                          },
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
                              isSaving ||
                                  effectiveFields.any(
                                    (f) =>
                                        f.type == CaseEditFieldType.file &&
                                        (isPickingFile[f.fieldName] ?? false),
                                  ) ||
                                  !checkHasChanges()
                              ? null
                              : () async {
                                  // ── 1. Check internet first ──
                                  if (!Globals.checkInternetWithToast()) {
                                    return;
                                  }

                                  // ── 2. Validate required fields ──
                                  for (final field in effectiveFields) {
                                    // Skip validation for hidden fields
                                    if (field.isVisible != null) {
                                      final currentVals = <String, dynamic>{};
                                      for (final f in effectiveFields) {
                                        switch (f.type) {
                                          case CaseEditFieldType.dropdown:
                                            currentVals[f.fieldName] =
                                                dropdownValues[f.fieldName];
                                            break;
                                          case CaseEditFieldType.date:
                                            currentVals[f.fieldName] =
                                                _parseDate(
                                                  textControllers[f.fieldName]
                                                          ?.text ??
                                                      '',
                                                );
                                            break;
                                          case CaseEditFieldType.text:
                                            currentVals[f.fieldName] =
                                                textControllers[f.fieldName]
                                                    ?.text ??
                                                '';
                                            break;
                                          case CaseEditFieldType.file:
                                            currentVals[f.fieldName] =
                                                fileNames[f.fieldName];
                                            break;
                                        }
                                      }
                                      if (!field.isVisible!(currentVals)) {
                                        continue;
                                      }
                                    }
                                    if (field.required) {
                                      switch (field.type) {
                                        case CaseEditFieldType.dropdown:
                                          if (dropdownValues[field.fieldName] ==
                                              null) {
                                            ToastService.show(
                                              'Please select ${field.label}',
                                              type: ToastType.error,
                                            );
                                            return;
                                          }
                                          break;
                                        case CaseEditFieldType.date:
                                          final controller =
                                              textControllers[field.fieldName];
                                          if (controller == null ||
                                              controller.text.isEmpty) {
                                            ToastService.show(
                                              'Please enter ${field.label}',
                                              type: ToastType.error,
                                            );
                                            return;
                                          }
                                          break;
                                        case CaseEditFieldType.text:
                                          final controller =
                                              textControllers[field.fieldName];
                                          if (controller == null ||
                                              controller.text.trim().isEmpty) {
                                            ToastService.show(
                                              'Please enter ${field.label}',
                                              type: ToastType.error,
                                            );
                                            return;
                                          }
                                          break;
                                        case CaseEditFieldType.file:
                                          if (fileNames[field.fieldName] ==
                                              null) {
                                            ToastService.show(
                                              'Please upload ${field.label}',
                                              type: ToastType.error,
                                            );
                                            return;
                                          }
                                          break;
                                      }
                                    }
                                  }

                                  setDialogState(() => isSaving = true);
                                  try {
                                    final user = Globals.userDetails;
                                    final isAdmin =
                                        user?.admin == true ||
                                        user?.adminAdvocate == true ||
                                        user?.designationId == null;

                                    // ── 3. Collect ONLY changed fields ──
                                    final Map<String, dynamic> changedCaseData =
                                        {'id': caseItem.id};
                                    final List<FileUploadInfo> uploadFiles = [];
                                    bool hasFileChanges = false;
                                    String? changedLastHearingSummary;
                                    bool lastHearingSummaryChanged = false;

                                    for (final field in effectiveFields) {
                                      final initialValue =
                                          initialValues?[field.fieldName];

                                      switch (field.type) {
                                        case CaseEditFieldType.dropdown:
                                          if (dropdownValues[field.fieldName] !=
                                              initialValue) {
                                            changedCaseData[field.fieldName] =
                                                dropdownValues[field.fieldName];
                                          }
                                          break;
                                        case CaseEditFieldType.date:
                                          final controller =
                                              textControllers[field.fieldName];
                                          if (controller != null) {
                                            final newDate = _parseDate(
                                              controller.text,
                                            );
                                            final oldDate =
                                                initialValue as DateTime?;
                                            if (newDate != null &&
                                                (oldDate == null ||
                                                    !DateUtils.isSameDay(
                                                      newDate,
                                                      oldDate,
                                                    ))) {
                                              changedCaseData[field.fieldName] =
                                                  newDate.toIso8601String();
                                            } else if (newDate == null &&
                                                oldDate != null) {
                                              changedCaseData[field.fieldName] =
                                                  null;
                                            }
                                          }
                                          break;
                                        case CaseEditFieldType.text:
                                          final controller =
                                              textControllers[field.fieldName];
                                          if (controller != null) {
                                            final newText = controller.text
                                                .trim();
                                            final oldText =
                                                initialValue?.toString() ?? '';
                                            if (newText != oldText) {
                                              // last_hearing_summary is NOT a cases table column –
                                              // it belongs to hearing_date.
                                              // Track separately.
                                              if (field.fieldName ==
                                                  'last_hearing_summary') {
                                                changedLastHearingSummary =
                                                    newText;
                                                lastHearingSummaryChanged =
                                                    true;
                                              } else {
                                                changedCaseData[field
                                                        .fieldName] =
                                                    newText;
                                              }
                                            }
                                          }
                                          break;
                                        case CaseEditFieldType.file:
                                          final hasNewFile =
                                              fileNames[field.fieldName] !=
                                              null;
                                          final isFileRemoved =
                                              fileRemoved[field.fieldName] ==
                                              true;
                                          if (hasNewFile || isFileRemoved) {
                                            hasFileChanges = true;
                                            if (isFileRemoved) {
                                              changedCaseData[field.fieldName] =
                                                  null;
                                            }
                                            if (kIsWeb) {
                                              if (fileBytes[field.fieldName] !=
                                                  null) {
                                                uploadFiles.add(
                                                  FileUploadInfo(
                                                    fieldName: field.fieldName,
                                                    storagePath:
                                                        '${field.fieldName}/${caseItem.id}_${DateTime.now().millisecondsSinceEpoch}.pdf',
                                                    file:
                                                        fileBytes[field
                                                            .fieldName]!,
                                                    fileExtension: 'pdf',
                                                  ),
                                                );
                                              }
                                            } else {
                                              if (filePaths[field.fieldName] !=
                                                  null) {
                                                uploadFiles.add(
                                                  FileUploadInfo(
                                                    fieldName: field.fieldName,
                                                    storagePath:
                                                        '${field.fieldName}/${caseItem.id}_${DateTime.now().millisecondsSinceEpoch}${p.extension(filePaths[field.fieldName]!)}',
                                                    file: File(
                                                      filePaths[field
                                                          .fieldName]!,
                                                    ),
                                                    fileExtension: p
                                                        .extension(
                                                          filePaths[field
                                                              .fieldName]!,
                                                        )
                                                        .replaceFirst('.', ''),
                                                  ),
                                                );
                                              }
                                            }
                                          }
                                          break;
                                      }
                                    }

                                    final hasCaseFieldChanges =
                                        changedCaseData.keys.length >
                                        1; // more than just 'id'
                                    final hasAnyChanges =
                                        hasCaseFieldChanges ||
                                        lastHearingSummaryChanged ||
                                        hasFileChanges;

                                    if (!hasAnyChanges) {
                                      if (context.mounted) {
                                        Navigator.of(context).pop();
                                        ToastService.show('No changes to save');
                                      }
                                      return;
                                    }

                                    if (uploadFiles.isNotEmpty &&
                                        !await SubscriptionGuard.ensureStorageForUploads(
                                          uploadFiles,
                                        )) {
                                      return;
                                    }

                                    // ── 4. Determine permission level ──
                                    bool canDirectUpdate = isAdmin;
                                    bool needsApproval = false;

                                    if (!isAdmin) {
                                      final permission = await userPermission(
                                        'cases',
                                      );
                                      if (!permission.hasCanUpdate) {
                                        throw Exception(
                                          'You do not have permission to update cases',
                                        );
                                      }
                                      needsApproval =
                                          permission.hasUpdateNeedsApproval;
                                      canDirectUpdate = !needsApproval;
                                    }

                                    if (canDirectUpdate) {
                                      // ── Direct update flow (admin OR
                                      //    can_update without approval) ──
                                      final syncOps = <SyncOp>[];

                                      // ── Handle status change from Closed to Ongoing ──
                                      if (changedCaseData.containsKey(
                                        'case_status',
                                      )) {
                                        final newStatus =
                                            changedCaseData['case_status']
                                                ?.toString();
                                        if (newStatus == 'Ongoing' &&
                                            caseItem.caseStatus == 'Closed') {
                                          // Status is changing from Closed to Ongoing
                                          // Delete old final_order_judgement_file from storage
                                          if (caseItem.finalOrderJudgementFile !=
                                                  null &&
                                              caseItem
                                                  .finalOrderJudgementFile!
                                                  .isNotEmpty) {
                                            try {
                                              await _deleteFileByUrl(
                                                caseItem
                                                    .finalOrderJudgementFile!,
                                              );
                                              debugPrint(
                                                'CaseEdit: ✓ Deleted final_order_judgement_file on status change to Ongoing',
                                              );
                                            } catch (e) {
                                              debugPrint(
                                                'CaseEdit: Failed to delete final_order_judgement_file: $e',
                                              );
                                            }
                                          }

                                          // Reset related fields to null
                                          changedCaseData['verdict'] = null;
                                          changedCaseData['decision_date'] =
                                              null;
                                          changedCaseData['final_order_judgement_file'] =
                                              null;

                                          // Mark file as removed if it existed
                                          if (caseItem.finalOrderJudgementFile !=
                                                  null &&
                                              caseItem
                                                  .finalOrderJudgementFile!
                                                  .isNotEmpty) {
                                            fileRemoved['final_order_judgement_file'] =
                                                true;
                                          }

                                          debugPrint(
                                            'CaseEdit: ✓ Reset verdict, decision_date, and final_order_judgement_file to null',
                                          );
                                        }
                                      }

                                      // Update hearing_date.summary if
                                      // last hearing summary changed
                                      if (lastHearingSummaryChanged &&
                                          changedLastHearingSummary != null &&
                                          changedLastHearingSummary
                                              .isNotEmpty) {
                                        final db = AppDatabase.instance;
                                        final hearings =
                                            await (db.select(db.hearingDates)
                                                  ..where(
                                                    (h) => h.caseId.equals(
                                                      caseItem.id,
                                                    ),
                                                  )
                                                  ..orderBy([
                                                    (h) => OrderingTerm.desc(
                                                      h.date,
                                                    ),
                                                  ])
                                                  ..limit(1))
                                                .get();
                                        if (hearings.isNotEmpty) {
                                          syncOps.add(
                                            SyncOp(
                                              tableName: 'hearing_date',
                                              type: SyncType.update,
                                              data: {
                                                'id': hearings.first.id,
                                                'summary':
                                                    changedLastHearingSummary,
                                              },
                                              description:
                                                  'Updated last hearing summary for ${caseItem.caseNumber ?? caseItem.id}',
                                            ),
                                          );
                                        }
                                      }

                                      // Update case fields (only changed ones)
                                      // Include file-only changes too: a newly
                                      // uploaded file is not added to
                                      // changedCaseData (only removals are),
                                      // so hasCaseFieldChanges would be false
                                      // and the SyncOp would be skipped,
                                      // causing a silent no-op on save.
                                      if (hasCaseFieldChanges ||
                                          hasFileChanges) {
                                        syncOps.add(
                                          SyncOp(
                                            tableName: 'cases',
                                            type: SyncType.update,
                                            data: changedCaseData,
                                            files: uploadFiles.isNotEmpty
                                                ? uploadFiles
                                                : null,
                                            description:
                                                'Updated case: ${caseItem.caseNumber ?? caseItem.id}',
                                            deleteOldFile:
                                                uploadFiles.isNotEmpty ||
                                                effectiveFields.any(
                                                  (f) =>
                                                      f.type ==
                                                          CaseEditFieldType
                                                              .file &&
                                                      fileRemoved[f
                                                              .fieldName] ==
                                                          true,
                                                ),
                                            clearFiles: effectiveFields
                                                .where(
                                                  (f) =>
                                                      f.type ==
                                                          CaseEditFieldType
                                                              .file &&
                                                      fileRemoved[f
                                                              .fieldName] ==
                                                          true,
                                                )
                                                .map((f) => f.fieldName)
                                                .toList(),
                                          ),
                                        );
                                      }

                                      if (syncOps.isNotEmpty) {
                                        await LocalToCloud.syncData(
                                          ops: syncOps,
                                          onPop: () {
                                            Navigator.of(context).pop();
                                            onSave();
                                            ToastService.show(
                                              'Case updated successfully',
                                              type: ToastType.success,
                                            );
                                          },
                                        );
                                      }
                                    } else {
                                      // ── Approval flow (can_update with
                                      //    update_needs_approval == true) ──
                                      final approvalId = const Uuid().v4();

                                      // Convert caseItem to snake_case for
                                      // old_data / new_data base
                                      final caseJsonCamelCase = caseItem
                                          .toJson();
                                      final caseJsonSnakeCase =
                                          <String, dynamic>{};
                                      for (final entry
                                          in caseJsonCamelCase.entries) {
                                        final snakeKey = entry.key.replaceAllMapped(
                                          RegExp(r'[A-Z]'),
                                          (match) =>
                                              '_${match.group(0)!.toLowerCase()}',
                                        );
                                        caseJsonSnakeCase[snakeKey] =
                                            entry.value;
                                      }

                                      // Build new_data: start with full old
                                      // row, overlay ONLY changed fields
                                      final newCaseData = <String, dynamic>{
                                        ...caseJsonSnakeCase,
                                      };
                                      for (final entry
                                          in changedCaseData.entries) {
                                        if (entry.key != 'id') {
                                          newCaseData[entry.key] = entry.value;
                                        }
                                      }

                                      // Handle file uploads for approval:
                                      // compute public URL and add to
                                      // newCaseData + approvalFiles
                                      List<FileUploadInfo> approvalFiles = [];
                                      for (final field in effectiveFields.where(
                                        (f) => f.type == CaseEditFieldType.file,
                                      )) {
                                        final hasNewFile =
                                            (kIsWeb
                                                ? fileBytes[field.fieldName]
                                                : filePaths[field.fieldName]) !=
                                            null;
                                        final isFileRemoved =
                                            fileRemoved[field.fieldName] ==
                                            true;

                                        if (hasNewFile) {
                                          if (kIsWeb) {
                                            final storagePath =
                                                '${field.fieldName}/${caseItem.id}_${DateTime.now().millisecondsSinceEpoch}.pdf';
                                            approvalFiles.add(
                                              FileUploadInfo(
                                                fieldName: field.fieldName,
                                                storagePath: storagePath,
                                                file:
                                                    fileBytes[field.fieldName]!,
                                                fileExtension: 'pdf',
                                              ),
                                            );
                                            final publicUrl =
                                                SupabaseStorageService.getObjectUrl(
                                                  storagePath,
                                                );
                                            newCaseData[field.fieldName] =
                                                publicUrl;
                                            newCaseData['${field.fieldName}_size'] =
                                                fileBytes[field.fieldName]!
                                                    .lengthInBytes
                                                    .toDouble();
                                          } else {
                                            final storagePath =
                                                '${field.fieldName}/${caseItem.id}_${DateTime.now().millisecondsSinceEpoch}${p.extension(filePaths[field.fieldName]!)}';
                                            final file = File(
                                              filePaths[field.fieldName]!,
                                            );
                                            approvalFiles.add(
                                              FileUploadInfo(
                                                fieldName: field.fieldName,
                                                storagePath: storagePath,
                                                file: file,
                                                fileExtension: p
                                                    .extension(
                                                      filePaths[field
                                                          .fieldName]!,
                                                    )
                                                    .replaceFirst('.', ''),
                                              ),
                                            );
                                            final publicUrl =
                                                SupabaseStorageService.getObjectUrl(
                                                  storagePath,
                                                );
                                            newCaseData[field.fieldName] =
                                                publicUrl;
                                            newCaseData['${field.fieldName}_size'] =
                                                file.lengthSync().toDouble();
                                          }
                                        } else if (isFileRemoved) {
                                          newCaseData[field.fieldName] = null;
                                        }
                                      }

                                      // Fetch hearing dates for approval data
                                      final db = AppDatabase.instance;
                                      final caseHearings =
                                          await (db.select(db.hearingDates)
                                                ..where(
                                                  (h) => h.caseId.equals(
                                                    caseItem.id,
                                                  ),
                                                )
                                                ..orderBy([
                                                  (h) =>
                                                      OrderingTerm.asc(h.date),
                                                ]))
                                              .get();

                                      // Build hearing dates with snake_case
                                      List<Map<String, dynamic>> toSnakeList(
                                        List<HearingDate> items,
                                      ) {
                                        return items.map((h) {
                                          final json = h.toJson();
                                          final snakeJson = <String, dynamic>{};
                                          for (final entry in json.entries) {
                                            final snakeKey = entry.key
                                                .replaceAllMapped(
                                                  RegExp(r'[A-Z]'),
                                                  (match) =>
                                                      '_${match.group(0)!.toLowerCase()}',
                                                );
                                            snakeJson[snakeKey] = entry.value;
                                          }
                                          return snakeJson;
                                        }).toList();
                                      }

                                      final oldHearingDates = toSnakeList(
                                        caseHearings,
                                      );
                                      final newHearingDates = toSnakeList(
                                        caseHearings,
                                      );

                                      // Apply changed last hearing summary
                                      if (lastHearingSummaryChanged &&
                                          changedLastHearingSummary != null &&
                                          changedLastHearingSummary
                                              .isNotEmpty &&
                                          newHearingDates.isNotEmpty) {
                                        newHearingDates.last['summary'] =
                                            changedLastHearingSummary;
                                      }

                                      // Build description listing changed
                                      // field labels
                                      final changedFieldLabels = <String>[];
                                      for (final field in effectiveFields) {
                                        final initialValue =
                                            initialValues?[field.fieldName];
                                        bool fieldChanged = false;
                                        switch (field.type) {
                                          case CaseEditFieldType.dropdown:
                                            fieldChanged =
                                                dropdownValues[field
                                                    .fieldName] !=
                                                initialValue;
                                            break;
                                          case CaseEditFieldType.date:
                                            final controller =
                                                textControllers[field
                                                    .fieldName];
                                            if (controller != null) {
                                              final newDate = _parseDate(
                                                controller.text,
                                              );
                                              final oldDate =
                                                  initialValue as DateTime?;
                                              fieldChanged =
                                                  (newDate != null &&
                                                      (oldDate == null ||
                                                          !DateUtils.isSameDay(
                                                            newDate,
                                                            oldDate,
                                                          ))) ||
                                                  (newDate == null &&
                                                      oldDate != null);
                                            }
                                            break;
                                          case CaseEditFieldType.text:
                                            final controller =
                                                textControllers[field
                                                    .fieldName];
                                            fieldChanged =
                                                controller != null &&
                                                controller.text.trim() !=
                                                    (initialValue?.toString() ??
                                                        '');
                                            break;
                                          case CaseEditFieldType.file:
                                            fieldChanged =
                                                fileNames[field.fieldName] !=
                                                    null ||
                                                fileRemoved[field.fieldName] ==
                                                    true;
                                            break;
                                        }
                                        if (fieldChanged) {
                                          changedFieldLabels.add(field.label);
                                        }
                                      }

                                      final caseOp = SyncOp(
                                        tableName: 'global_approval',
                                        type: SyncType.insert,
                                        description:
                                            'Sent case update request for approval: ${caseItem.caseNumber ?? caseItem.id}',
                                        data: {
                                          'id': approvalId,
                                          'description':
                                              'Case Update Request (${changedFieldLabels.join(', ')}): ${caseItem.caseNumber ?? caseItem.id}',
                                          'approval_type': 'Update',
                                          'status': 'Pending',
                                          'action_by': user!.id,
                                          'firm_id': Globals.firmDetails?.id,
                                          'table_name': 'cases',
                                          'update_or_delete_row_id':
                                              caseItem.id,
                                          'old_data': jsonEncode(
                                            <String, dynamic>{
                                              ...caseJsonSnakeCase,
                                              'hearing_dates': oldHearingDates,
                                            },
                                          ),
                                          'new_data': jsonEncode(
                                            <String, dynamic>{
                                              ...newCaseData,
                                              'hearing_dates': newHearingDates,
                                            },
                                          ),
                                        },
                                        files: approvalFiles.isNotEmpty
                                            ? approvalFiles
                                            : null,
                                      );

                                      // Add notification
                                      final recipientIds =
                                          await getApprovalRecipients('case');
                                      if (recipientIds.isNotEmpty) {
                                        final notificationOp = SyncOp(
                                          tableName: 'notifications',
                                          type: SyncType.insert,
                                          description:
                                              'Created approval notification for case update',
                                          data: {
                                            'id': const Uuid().v4(),
                                            'title': 'Case Update Request',
                                            'text':
                                                'A request to update case "${caseItem.caseNumber ?? caseItem.id}" has been initiated by ${user.name ?? 'Employee'}.',
                                            'route_page':
                                                'global_approval_phone',
                                            'send_to': jsonEncode(recipientIds),
                                          },
                                        );

                                        await LocalToCloud.syncData(
                                          ops: [caseOp, notificationOp],
                                          onPop: () {
                                            Navigator.of(context).pop();
                                            onSave();
                                            ToastService.show(
                                              'Approval request sent successfully',
                                              type: ToastType.success,
                                            );
                                          },
                                        );
                                      } else {
                                        await LocalToCloud.syncData(
                                          ops: [caseOp],
                                          onPop: () {
                                            Navigator.of(context).pop();
                                            onSave();
                                            ToastService.show(
                                              'Approval request sent successfully',
                                              type: ToastType.success,
                                            );
                                          },
                                        );
                                      }
                                    }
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
                            padding: const EdgeInsets.symmetric(vertical: 14),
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
        },
      );
    }

    if (!isCompact) {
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
                child: buildEditContent(),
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
    } else {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        enableDrag: false,
        builder: (context) {
          return SizedBox(height: double.infinity, child: buildEditContent());
        },
      );
    }
  }

  // Backward compatibility wrapper
  @Deprecated('Use CaseEditDialog.show with field configuration instead')
  static void showStatusVerdictEdit({
    required BuildContext context,
    required Case caseItem,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    DateTime? lastHearingDate,
    String? lastHearingSummary,
    required VoidCallback onSave,
  }) {
    final fields = <CaseEditFieldConfig>[
      CaseEditFieldConfig(
        fieldName: 'case_status',
        label: 'Case Status',
        type: CaseEditFieldType.dropdown,
        hintText: 'Select Status',
        dropdownItems: [
          DropdownMenuItem(value: 'Closed', child: Text('Closed')),
          DropdownMenuItem(value: 'Ongoing', child: Text('Ongoing')),
        ],
      ),
      CaseEditFieldConfig(
        fieldName: 'hearing_summary',
        label: 'Last Hearing Summary',
        type: CaseEditFieldType.text,
        hintText: 'Enter last hearing summary...',
        required: true,
        isVisible: (values) => values['case_status'] == 'Closed',
      ),
      CaseEditFieldConfig(
        fieldName: 'decision_date',
        label: 'Decision Date',
        type: CaseEditFieldType.date,
        hintText: 'DD/MM/YYYY',
        icon: Icons.calendar_month_rounded,
        required: true,
        isVisible: (values) => values['case_status'] == 'Closed',
      ),
      CaseEditFieldConfig(
        fieldName: 'verdict',
        label: 'Verdict',
        type: CaseEditFieldType.dropdown,
        hintText: 'Select Verdict',
        dropdownItems: [
          DropdownMenuItem(value: 'Won', child: Text('Won')),
          DropdownMenuItem(value: 'Lost', child: Text('Lost')),
          DropdownMenuItem(value: 'Withdrawn', child: Text('Withdrawn')),
        ],
        required: true,
        isVisible: (values) => values['case_status'] == 'Closed',
      ),
      CaseEditFieldConfig(
        fieldName: 'final_order_judgement_file',
        label: 'Final Order Judgement File',
        type: CaseEditFieldType.file,
        required: true,
        isVisible: (values) => values['case_status'] == 'Closed',
      ),
    ];

    final initialValues = <String, dynamic>{
      'case_status': caseItem.caseStatus,
      'hearing_summary': lastHearingSummary,
      'decision_date': caseItem.decisionDate,
      'verdict': caseItem.verdict,
    };

    show(
      context: context,
      caseItem: caseItem,
      colorScheme: colorScheme,
      textTheme: textTheme,
      fields: fields,
      initialValues: initialValues,
      dialogTitle: 'Edit Case Status & Verdict',
      onSave: onSave,
    );
  }

  /// Helper method to delete a file from Supabase Storage by URL
  static Future<void> _deleteFileByUrl(String url) async {
    try {
      await SupabaseStorageService.deleteFileByUrl(fileUrl: url);
      debugPrint('CaseEdit: ✓ Deleted file from storage');
    } catch (e) {
      debugPrint('CaseEdit: Failed to delete file from storage: $e');
    }
  }

  /// Show dialog for editing Investigation Details.
  static void showInvestigationEdit({
    required BuildContext context,
    required Case caseItem,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required VoidCallback onSave,
  }) {
    final fields = <CaseEditFieldConfig>[
      CaseEditFieldConfig(
        fieldName: 'police_station',
        label: 'Police Station',
        type: CaseEditFieldType.text,
        hintText: 'Enter police station name',
      ),
      CaseEditFieldConfig(
        fieldName: 'fir_number',
        label: 'FIR Number',
        type: CaseEditFieldType.text,
        hintText: 'Enter FIR number',
        isNumberWithSlash: true,
      ),
      CaseEditFieldConfig(
        fieldName: 'under_section',
        label: 'Under Section',
        type: CaseEditFieldType.text,
        hintText: 'e.g. IPC 302, NDPS 20',
        isUpperCase: true,
      ),
      CaseEditFieldConfig(
        fieldName: 'investigation_officer',
        label: 'Investigation Officer',
        type: CaseEditFieldType.text,
        hintText: 'Enter officer name',
      ),
      CaseEditFieldConfig(
        fieldName: 'investigation_officer_contact_number',
        label: 'Officer Contact Number',
        type: CaseEditFieldType.text,
        hintText: 'Enter contact number',
        isOnlyNumber: true,
        maxLength: 10,
      ),
    ];

    final initialValues = <String, dynamic>{
      'police_station': caseItem.policeStation,
      'fir_number': caseItem.firNumber,
      'under_section': caseItem.underSection,
      'investigation_officer': caseItem.investigationOfficer,
      'investigation_officer_contact_number':
          caseItem.investigationOfficerContactNumber,
    };

    show(
      context: context,
      caseItem: caseItem,
      colorScheme: colorScheme,
      textTheme: textTheme,
      fields: fields,
      initialValues: initialValues,
      dialogTitle: 'Edit Investigation Details',
      headerIcon: Icons.manage_search_rounded,
      onSave: onSave,
    );
  }

  /// Show dialog for editing Proceedings & Representation.
  /// Mirrors the same section from [AddNewCase] with nested
  /// Applicant/Respondent client+advocate dropdowns and text fields.
  static void showProceedingsEdit({
    required BuildContext context,
    required Case caseItem,
    required List<Client> clients,
    required List<AppUser> advocates,
    required bool canCreateClient,
    required bool canViewAllAdvocates,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required VoidCallback onSave,
  }) {
    // ── Mutable state (captured by closure, mutated inside setDialogState) ──
    final Map<String, dynamic> proc = {
      'courtProceeding': caseItem.courtProceeding,
      'applicantClientId': caseItem.applicantClientId,
      'applicantAdvocateId': caseItem.applicantAdvocateId,
      'respondentClientId': caseItem.respondentClientId,
      'respondentAdvocateId': caseItem.respondentAdvocateId,
    };

    final respondentNameCtrl = TextEditingController(
      text: caseItem.respondentName ?? '',
    );
    final respondentAddressCtrl = TextEditingController(
      text: caseItem.respondentAddress ?? '',
    );
    final respondentContactCtrl = TextEditingController(
      text: caseItem.respondentContactNumber ?? '',
    );
    final respondentAdvNameCtrl = TextEditingController(
      text: caseItem.respondentAdvocateName ?? '',
    );
    final applicantNameCtrl = TextEditingController(
      text: caseItem.applicantName ?? '',
    );
    final applicantAddressCtrl = TextEditingController(
      text: caseItem.applicantAddress ?? '',
    );
    final applicantContactCtrl = TextEditingController(
      text: caseItem.applicantContactNumber ?? '',
    );
    final applicantAdvNameCtrl = TextEditingController(
      text: caseItem.applicantAdvocateName ?? '',
    );

    bool isSaving = false;

    // Filter advocates based on can_view_all permission
    final currentUserId = Globals.userDetails?.userId;
    final filteredAdvocates = canViewAllAdvocates
        ? advocates
        : advocates.where((a) => a.id == currentUserId).toList();

    bool checkHasChanges() {
      if (proc['courtProceeding'] != caseItem.courtProceeding) return true;
      if (proc['courtProceeding'] == 'Applicant') {
        if (proc['applicantClientId'] != caseItem.applicantClientId) {
          return true;
        }
        if (proc['applicantAdvocateId'] != caseItem.applicantAdvocateId) {
          return true;
        }
        if (respondentNameCtrl.text.trim() != (caseItem.respondentName ?? '')) {
          return true;
        }
        if (respondentAddressCtrl.text.trim() !=
            (caseItem.respondentAddress ?? '')) {
          return true;
        }
        if (respondentContactCtrl.text.trim() !=
            (caseItem.respondentContactNumber ?? '')) {
          return true;
        }
        if (respondentAdvNameCtrl.text.trim() !=
            (caseItem.respondentAdvocateName ?? '')) {
          return true;
        }
      } else if (proc['courtProceeding'] == 'Respondent') {
        if (proc['respondentClientId'] != caseItem.respondentClientId) {
          return true;
        }
        if (proc['respondentAdvocateId'] != caseItem.respondentAdvocateId) {
          return true;
        }
        if (applicantNameCtrl.text.trim() != (caseItem.applicantName ?? '')) {
          return true;
        }
        if (applicantAddressCtrl.text.trim() !=
            (caseItem.applicantAddress ?? '')) {
          return true;
        }
        if (applicantContactCtrl.text.trim() !=
            (caseItem.applicantContactNumber ?? '')) {
          return true;
        }
        if (applicantAdvNameCtrl.text.trim() !=
            (caseItem.applicantAdvocateName ?? '')) {
          return true;
        }
      }
      return false;
    }

    Widget buildNestedCard({
      Key? key,
      required BuildContext ctx,
      required String title,
      required IconData icon,
      required Color iconColor,
      required bool isClientSide,
      bool isRespondentMode = false,
      required void Function(void Function()) setDialogState,
    }) {
      final t = Theme.of(ctx);
      final cs = t.colorScheme;

      void showAddClient() {
        if (AppBreakpoints.isCompact(ctx)) {
          showModalBottomSheet(
            context: ctx,
            isScrollControlled: true,
            useSafeArea: true,
            enableDrag: false,
            builder: (c) => SizedBox(
              height: double.infinity,
              child: AddOrEditClient(onCreated: () => Navigator.pop(c)),
            ),
          );
        } else {
          showGeneralDialog(
            context: ctx,
            barrierDismissible: true,
            barrierLabel: 'Dismiss',
            barrierColor: Colors.black.withValues(alpha: 0.5),
            transitionDuration: const Duration(milliseconds: 300),
            pageBuilder: (c, a, s) => Align(
              alignment: Alignment.centerRight,
              child: Material(
                color: Colors.transparent,
                child: SizedBox(
                  width: 500,
                  height: double.infinity,
                  child: AddOrEditClient(onCreated: () => Navigator.pop(c)),
                ),
              ),
            ),
            transitionBuilder: (c, a, s, child) => SlideTransition(
              position:
                  Tween<Offset>(
                    begin: const Offset(1, 0),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(parent: a, curve: Curves.easeInOutCubic),
                  ),
              child: child,
            ),
          );
        }
      }

      Widget clientDropdown({
        required String? value,
        required String titleText,
        required void Function(String?) onChanged,
      }) {
        return CustomDropdown<String>(
          value: value,
          title: titleText,
          hintText: 'Select client',
          isRequired: true,
          items: clients.map((client) {
            return DropdownMenuItem<String>(
              value: client.id,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    client.org ? Icons.business : Icons.person,
                    size: 18,
                    color: cs.onSurface.withValues(alpha: 0.6),
                  ),
                  const SizedBox(width: 8),
                  Text(client.name ?? ''),
                ],
              ),
            );
          }).toList(),
          showAddButton: canCreateClient,
          addButtonText: 'Add New Client',
          addButtonIcon: Icons.person_add_rounded,
          onAddPressed: canCreateClient ? () => showAddClient() : null,
          onChanged: (val) {
            setDialogState(() => onChanged(val));
          },
        );
      }

      Widget advocateDropdown({
        required String? value,
        required void Function(String?) onChanged,
      }) {
        return CustomDropdown<String>(
          value: value,
          title: 'Select Advocate',
          hintText: 'Select advocate',
          isRequired: true,
          items: filteredAdvocates.map((advocate) {
            return DropdownMenuItem<String>(
              value: advocate.id,
              child: Text(advocate.name ?? ''),
            );
          }).toList(),
          onChanged: (val) {
            setDialogState(() => onChanged(val));
          },
        );
      }

      return Container(
        key: key,
        margin: const EdgeInsets.only(top: 16),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: cs.outline.withValues(alpha: 0.8)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: iconColor, size: 18),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: t.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Divider(color: cs.outline.withValues(alpha: 0.8), height: 1),
            const SizedBox(height: 12),
            if (isClientSide && !isRespondentMode) ...[
              clientDropdown(
                value: proc['applicantClientId'] as String?,
                titleText: 'Select Applicant Client',
                onChanged: (v) => proc['applicantClientId'] = v,
              ),
              const SizedBox(height: 16),
              advocateDropdown(
                value: proc['applicantAdvocateId'] as String?,
                onChanged: (v) => proc['applicantAdvocateId'] = v,
              ),
            ] else if (isClientSide && isRespondentMode) ...[
              clientDropdown(
                value: proc['respondentClientId'] as String?,
                titleText: 'Select Respondent Client',
                onChanged: (v) => proc['respondentClientId'] = v,
              ),
              const SizedBox(height: 16),
              advocateDropdown(
                value: proc['respondentAdvocateId'] as String?,
                onChanged: (v) => proc['respondentAdvocateId'] = v,
              ),
            ] else if (!isClientSide && !isRespondentMode) ...[
              CustomTextField(
                controller: respondentNameCtrl,
                title: 'Respondent Name',
                hintText: 'Enter respondent name',
                isRequired: true,
                capitalization: TextCapitalization.words,
              ),
              const SizedBox(height: 16),
              CustomTextField(
                controller: respondentAddressCtrl,
                title: 'Address',
                hintText: 'Enter address',
                isRequired: true,
              ),
              const SizedBox(height: 16),
              CustomTextField(
                controller: respondentContactCtrl,
                title: 'Contact Number',
                hintText: 'Enter contact number',
                isOnlyNumber: true,
                minLength: 10,
                maxLength: 10,
              ),
              const SizedBox(height: 16),
              CustomTextField(
                controller: respondentAdvNameCtrl,
                title: 'Advocate Name',
                hintText: 'Enter advocate name',
                isRequired: true,
                capitalization: TextCapitalization.words,
              ),
            ] else ...[
              CustomTextField(
                controller: applicantNameCtrl,
                title: 'Applicant Name',
                hintText: 'Enter applicant name',
                isRequired: true,
                capitalization: TextCapitalization.words,
              ),
              const SizedBox(height: 16),
              CustomTextField(
                controller: applicantAddressCtrl,
                title: 'Address',
                hintText: 'Enter address',
                isRequired: true,
              ),
              const SizedBox(height: 16),
              CustomTextField(
                controller: applicantContactCtrl,
                title: 'Contact Number',
                hintText: 'Enter contact number',
                isOnlyNumber: true,
                minLength: 10,
                maxLength: 10,
              ),
              const SizedBox(height: 16),
              CustomTextField(
                controller: applicantAdvNameCtrl,
                title: 'Advocate Name',
                hintText: 'Enter advocate name',
                isRequired: true,
                capitalization: TextCapitalization.words,
              ),
            ],
          ],
        ),
      );
    }

    void handleClose(BuildContext dialogCtx) {
      if (!checkHasChanges()) {
        Navigator.of(dialogCtx).pop();
        return;
      }
      ConfirmationDialog.show(
        context: dialogCtx,
        title: 'Discard Changes?',
        message:
            'Are you sure you want to discard your changes? All edits will be lost.',
        confirmText: 'Discard',
        cancelText: 'Keep Editing',
        isDestructive: true,
        icon: Icons.delete_outline_rounded,
        onConfirm: () => Navigator.of(dialogCtx).pop(),
      );
    }

    final isCompact = AppBreakpoints.isCompact(context);

    Widget buildContent() {
      return StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, result) {
              if (didPop) return;
              handleClose(dialogCtx);
            },
            child: SafeArea(
              child: Container(
                width: isCompact ? double.infinity : 500,
                constraints: BoxConstraints(
                  maxWidth: isCompact ? double.infinity : 500,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surface,
                  borderRadius: !isCompact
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
                          Expanded(
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: colorScheme.primary.withValues(
                                      alpha: 0.1,
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Icon(
                                    Icons.gavel,
                                    color: colorScheme.primary,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    'Proceedings & Representation',
                                    style: textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => handleClose(dialogCtx),
                            icon: const Icon(Icons.close_rounded),
                            tooltip: 'Close',
                          ),
                        ],
                      ),
                    ),
                    // Content
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            CustomDropdown<String>(
                              value: proc['courtProceeding'] as String?,
                              title: 'Court Proceeding',
                              hintText: 'Select Court Proceeding',
                              isRequired: true,
                              items: const [
                                DropdownMenuItem(
                                  value: 'Applicant',
                                  child: Text('Applicant'),
                                ),
                                DropdownMenuItem(
                                  value: 'Respondent',
                                  child: Text('Respondent'),
                                ),
                              ],
                              onChanged: (val) {
                                setDialogState(() {
                                  proc['courtProceeding'] = val;
                                  proc['applicantClientId'] = null;
                                  proc['applicantAdvocateId'] = null;
                                  proc['respondentClientId'] = null;
                                  proc['respondentAdvocateId'] = null;
                                  respondentNameCtrl.clear();
                                  respondentAddressCtrl.clear();
                                  respondentContactCtrl.clear();
                                  respondentAdvNameCtrl.clear();
                                  applicantNameCtrl.clear();
                                  applicantAddressCtrl.clear();
                                  applicantContactCtrl.clear();
                                  applicantAdvNameCtrl.clear();
                                });
                              },
                            ),
                            if (proc['courtProceeding'] != null) ...[
                              if (proc['courtProceeding'] == 'Applicant') ...[
                                const SizedBox(height: 8),
                                buildNestedCard(
                                  key: ValueKey(
                                    'applicant_${proc['applicantClientId']}-${proc['applicantAdvocateId']}',
                                  ),
                                  ctx: dialogCtx,
                                  title: 'Applicant Details',
                                  icon: CupertinoIcons.person_fill,
                                  iconColor: colorScheme.primary,
                                  isClientSide: true,
                                  setDialogState: setDialogState,
                                ),
                                const SizedBox(height: 8),
                                buildNestedCard(
                                  key: ValueKey(
                                    'respondent_text_${DateTime.now().millisecondsSinceEpoch}',
                                  ),
                                  ctx: dialogCtx,
                                  title: 'Respondent Details',
                                  icon: CupertinoIcons.person_fill,
                                  iconColor: colorScheme.primary,
                                  isClientSide: false,
                                  setDialogState: setDialogState,
                                ),
                              ] else ...[
                                const SizedBox(height: 8),
                                buildNestedCard(
                                  key: ValueKey(
                                    'respondent_${proc['respondentClientId']}-${proc['respondentAdvocateId']}',
                                  ),
                                  ctx: dialogCtx,
                                  title: 'Respondent Details',
                                  icon: CupertinoIcons.person_fill,
                                  iconColor: colorScheme.primary,
                                  isClientSide: true,
                                  isRespondentMode: true,
                                  setDialogState: setDialogState,
                                ),
                                const SizedBox(height: 8),
                                buildNestedCard(
                                  key: ValueKey(
                                    'applicant_text_${DateTime.now().millisecondsSinceEpoch}',
                                  ),
                                  ctx: dialogCtx,
                                  title: 'Applicant Details',
                                  icon: CupertinoIcons.person_fill,
                                  iconColor: colorScheme.primary,
                                  isClientSide: false,
                                  isRespondentMode: true,
                                  setDialogState: setDialogState,
                                ),
                              ],
                            ],
                          ],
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
                          onPressed: isSaving || !checkHasChanges()
                              ? null
                              : () async {
                                  // 1. Internet check
                                  if (!Globals.checkInternetWithToast()) {
                                    return;
                                  }

                                  // 2. Validate
                                  final cp = proc['courtProceeding'] as String?;
                                  if (cp == null) {
                                    ToastService.show(
                                      'Please select Court Proceeding',
                                      type: ToastType.error,
                                    );
                                    return;
                                  }
                                  if (cp == 'Applicant') {
                                    if (proc['applicantClientId'] == null) {
                                      ToastService.show(
                                        'Please select Applicant Client',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                    if (proc['applicantAdvocateId'] == null) {
                                      ToastService.show(
                                        'Please select Advocate',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                    if (respondentNameCtrl.text
                                        .trim()
                                        .isEmpty) {
                                      ToastService.show(
                                        'Please enter Respondent Name',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                    if (respondentAddressCtrl.text
                                        .trim()
                                        .isEmpty) {
                                      ToastService.show(
                                        'Please enter Respondent Address',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                    if (respondentAdvNameCtrl.text
                                        .trim()
                                        .isEmpty) {
                                      ToastService.show(
                                        'Please enter Respondent Advocate Name',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                  } else {
                                    if (proc['respondentClientId'] == null) {
                                      ToastService.show(
                                        'Please select Respondent Client',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                    if (proc['respondentAdvocateId'] == null) {
                                      ToastService.show(
                                        'Please select Advocate',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                    if (applicantNameCtrl.text.trim().isEmpty) {
                                      ToastService.show(
                                        'Please enter Applicant Name',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                    if (applicantAddressCtrl.text
                                        .trim()
                                        .isEmpty) {
                                      ToastService.show(
                                        'Please enter Applicant Address',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                    if (applicantAdvNameCtrl.text
                                        .trim()
                                        .isEmpty) {
                                      ToastService.show(
                                        'Please enter Applicant Advocate Name',
                                        type: ToastType.error,
                                      );
                                      return;
                                    }
                                  }

                                  if (!checkHasChanges()) {
                                    Navigator.of(dialogCtx).pop();
                                    ToastService.show('No changes to save');
                                    return;
                                  }

                                  setDialogState(() => isSaving = true);
                                  try {
                                    final user = Globals.userDetails;
                                    final isAdmin =
                                        user?.admin == true ||
                                        user?.adminAdvocate == true ||
                                        user?.designationId == null;

                                    final changedCaseData = <String, dynamic>{
                                      'id': caseItem.id,
                                      'court_proceeding': cp,
                                    };
                                    String appendLog(
                                      String? existingLogJson,
                                      dynamic newAdvocate,
                                    ) {
                                      List<dynamic> logs = [];
                                      if (existingLogJson != null &&
                                          existingLogJson.isNotEmpty) {
                                        try {
                                          logs = jsonDecode(existingLogJson);
                                        } catch (_) {}
                                      }
                                      logs.add({
                                        'date': DateTime.now()
                                            .toUtc()
                                            .toIso8601String(),
                                        'advocate': newAdvocate,
                                      });
                                      return jsonEncode(logs);
                                    }

                                    if (cp == 'Applicant') {
                                      changedCaseData['applicant_client_id'] =
                                          proc['applicantClientId'];
                                      changedCaseData['applicant_advocate_id'] =
                                          proc['applicantAdvocateId'];
                                      changedCaseData['applicant_advocate_name'] =
                                          null;
                                      changedCaseData['respondent_client_id'] =
                                          null;
                                      changedCaseData['respondent_advocate_id'] =
                                          null;
                                      changedCaseData['respondent_advocate_name'] =
                                          respondentAdvNameCtrl.text.trim();
                                      changedCaseData['applicant_name'] = null;
                                      changedCaseData['respondent_name'] =
                                          respondentNameCtrl.text.trim();
                                      changedCaseData['applicant_address'] =
                                          null;
                                      changedCaseData['respondent_address'] =
                                          respondentAddressCtrl.text.trim();
                                      changedCaseData['applicant_contact_number'] =
                                          null;
                                      changedCaseData['respondent_contact_number'] =
                                          respondentContactCtrl.text
                                              .trim()
                                              .isEmpty
                                          ? null
                                          : respondentContactCtrl.text.trim();

                                      if (proc['applicantAdvocateId'] !=
                                              caseItem.applicantAdvocateId ||
                                          cp != caseItem.courtProceeding) {
                                        changedCaseData['applicant_advocate_logs'] =
                                            appendLog(
                                              caseItem.applicantAdvocateLogs,
                                              proc['applicantAdvocateId'],
                                            );
                                      }
                                      if (respondentAdvNameCtrl.text.trim() !=
                                              (caseItem
                                                      .respondentAdvocateName ??
                                                  '') ||
                                          cp != caseItem.courtProceeding) {
                                        changedCaseData['respondent_advocate_logs'] =
                                            appendLog(
                                              caseItem.respondentAdvocateLogs,
                                              respondentAdvNameCtrl.text.trim(),
                                            );
                                      }
                                    } else {
                                      changedCaseData['respondent_client_id'] =
                                          proc['respondentClientId'];
                                      changedCaseData['respondent_advocate_id'] =
                                          proc['respondentAdvocateId'];
                                      changedCaseData['respondent_advocate_name'] =
                                          null;
                                      changedCaseData['applicant_client_id'] =
                                          null;
                                      changedCaseData['applicant_advocate_id'] =
                                          null;
                                      changedCaseData['applicant_advocate_name'] =
                                          applicantAdvNameCtrl.text.trim();
                                      changedCaseData['respondent_name'] = null;
                                      changedCaseData['applicant_name'] =
                                          applicantNameCtrl.text.trim();
                                      changedCaseData['respondent_address'] =
                                          null;
                                      changedCaseData['applicant_address'] =
                                          applicantAddressCtrl.text.trim();
                                      changedCaseData['respondent_contact_number'] =
                                          null;
                                      changedCaseData['applicant_contact_number'] =
                                          applicantContactCtrl.text
                                              .trim()
                                              .isEmpty
                                          ? null
                                          : applicantContactCtrl.text.trim();

                                      if (proc['respondentAdvocateId'] !=
                                              caseItem.respondentAdvocateId ||
                                          cp != caseItem.courtProceeding) {
                                        changedCaseData['respondent_advocate_logs'] =
                                            appendLog(
                                              caseItem.respondentAdvocateLogs,
                                              proc['respondentAdvocateId'],
                                            );
                                      }
                                      if (applicantAdvNameCtrl.text.trim() !=
                                              (caseItem.applicantAdvocateName ??
                                                  '') ||
                                          cp != caseItem.courtProceeding) {
                                        changedCaseData['applicant_advocate_logs'] =
                                            appendLog(
                                              caseItem.applicantAdvocateLogs,
                                              applicantAdvNameCtrl.text.trim(),
                                            );
                                      }
                                    }

                                    bool canDirectUpdate = isAdmin;
                                    bool needsApproval = false;
                                    if (!isAdmin) {
                                      final permission = await userPermission(
                                        'cases',
                                      );
                                      if (!permission.hasCanUpdate) {
                                        throw Exception(
                                          'You do not have permission to update cases',
                                        );
                                      }
                                      needsApproval =
                                          permission.hasUpdateNeedsApproval;
                                      canDirectUpdate = !needsApproval;
                                    }

                                    if (canDirectUpdate) {
                                      await LocalToCloud.syncData(
                                        ops: [
                                          SyncOp(
                                            tableName: 'cases',
                                            type: SyncType.update,
                                            data: changedCaseData,
                                            description:
                                                'Updated proceedings for ${caseItem.caseNumber ?? caseItem.id}',
                                          ),
                                        ],
                                        onPop: () {
                                          Navigator.of(dialogCtx).pop();
                                          onSave();
                                          ToastService.show(
                                            'Proceedings updated successfully',
                                            type: ToastType.success,
                                          );
                                        },
                                      );
                                    } else {
                                      // Approval flow
                                      final approvalId = const Uuid().v4();
                                      final caseCamel = caseItem.toJson();
                                      final caseSnake = <String, dynamic>{};
                                      for (final e in caseCamel.entries) {
                                        final sk = e.key.replaceAllMapped(
                                          RegExp(r'[A-Z]'),
                                          (m) =>
                                              '_${m.group(0)!.toLowerCase()}',
                                        );
                                        caseSnake[sk] = e.value;
                                      }
                                      final newCaseData = <String, dynamic>{
                                        ...caseSnake,
                                      };
                                      for (final e in changedCaseData.entries) {
                                        if (e.key != 'id') {
                                          newCaseData[e.key] = e.value;
                                        }
                                      }

                                      final db = AppDatabase.instance;
                                      final caseHrs =
                                          await (db.select(db.hearingDates)
                                                ..where(
                                                  (h) => h.caseId.equals(
                                                    caseItem.id,
                                                  ),
                                                )
                                                ..orderBy([
                                                  (h) =>
                                                      OrderingTerm.asc(h.date),
                                                ]))
                                              .get();
                                      final oldHrs = caseHrs.map((h) {
                                        final j = h.toJson();
                                        final sj = <String, dynamic>{};
                                        for (final e in j.entries) {
                                          final sk = e.key.replaceAllMapped(
                                            RegExp(r'[A-Z]'),
                                            (m) =>
                                                '_${m.group(0)!.toLowerCase()}',
                                          );
                                          sj[sk] = e.value;
                                        }
                                        return sj;
                                      }).toList();
                                      final newHrs = <Map<String, dynamic>>[
                                        ...oldHrs,
                                      ];

                                      final caseOp = SyncOp(
                                        tableName: 'global_approval',
                                        type: SyncType.insert,
                                        description:
                                            'Sent proceedings update request for approval: ${caseItem.caseNumber ?? caseItem.id}',
                                        data: {
                                          'id': approvalId,
                                          'description':
                                              'Case Update Request (Proceedings & Representation): ${caseItem.caseNumber ?? caseItem.id}',
                                          'approval_type': 'Update',
                                          'status': 'Pending',
                                          'action_by': user!.id,
                                          'firm_id': Globals.firmDetails?.id,
                                          'table_name': 'cases',
                                          'update_or_delete_row_id':
                                              caseItem.id,
                                          'old_data': jsonEncode(
                                            <String, dynamic>{
                                              ...caseSnake,
                                              'hearing_dates': oldHrs,
                                            },
                                          ),
                                          'new_data':
                                              jsonEncode(<String, dynamic>{
                                                ...newCaseData,
                                                'hearing_dates': newHrs,
                                              }),
                                        },
                                      );

                                      final recipientIds =
                                          await getApprovalRecipients('case');
                                      if (recipientIds.isNotEmpty) {
                                        final notifOp = SyncOp(
                                          tableName: 'notifications',
                                          type: SyncType.insert,
                                          description:
                                              'Created approval notification for proceedings update',
                                          data: {
                                            'id': const Uuid().v4(),
                                            'title': 'Case Update Request',
                                            'text':
                                                'A request to update proceedings for case "${caseItem.caseNumber ?? caseItem.id}" has been initiated by ${user.name ?? 'Employee'}.',
                                            'route_page':
                                                'global_approval_phone',
                                            'send_to': jsonEncode(recipientIds),
                                          },
                                        );
                                        await LocalToCloud.syncData(
                                          ops: [caseOp, notifOp],
                                          onPop: () {
                                            Navigator.of(dialogCtx).pop();
                                            onSave();
                                            ToastService.show(
                                              'Approval request sent successfully',
                                              type: ToastType.success,
                                            );
                                          },
                                        );
                                      } else {
                                        await LocalToCloud.syncData(
                                          ops: [caseOp],
                                          onPop: () {
                                            Navigator.of(dialogCtx).pop();
                                            onSave();
                                            ToastService.show(
                                              'Approval request sent successfully',
                                              type: ToastType.success,
                                            );
                                          },
                                        );
                                      }
                                    }
                                  } catch (e) {
                                    ToastService.show(
                                      'Failed to update: $e',
                                      type: ToastType.error,
                                    );
                                  } finally {
                                    if (dialogCtx.mounted) {
                                      setDialogState(() => isSaving = false);
                                    }
                                  }
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: colorScheme.primary,
                            foregroundColor: colorScheme.onPrimary,
                            padding: const EdgeInsets.symmetric(vertical: 14),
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
        },
      );
    }

    if (!isCompact) {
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
                child: buildContent(),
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
    } else {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        enableDrag: false,
        builder: (context) {
          return SizedBox(height: double.infinity, child: buildContent());
        },
      );
    }
  }
}
