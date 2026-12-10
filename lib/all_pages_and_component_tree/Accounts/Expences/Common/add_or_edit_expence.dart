import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:avdok/Global/layout/responsive_layout.dart';
import '../../../../services/supabase_storage_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import 'package:intl/intl.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/multiselect_dropdown.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/Components/section_card.dart';
import 'package:avdok/services/subscription_guard.dart';
import 'upi_apps.dart';

class AddOrEditExpence extends StatefulWidget {
  const AddOrEditExpence({
    required this.onCreated,
    this.expense,
    this.recurringHeader,
    this.edit = false,
    super.key,
  });

  final void Function() onCreated;

  final Expense? expense;

  final RecurringExpenseHeader? recurringHeader;

  final bool edit;

  @override
  State<AddOrEditExpence> createState() {
    return _AddOrEditExpenceState();
  }
}

class _AddOrEditExpenceState extends State<AddOrEditExpence> {
  final _formKey = GlobalKey<FormState>();
  bool _isSaving = false;

  String _expenceType = 'Normal';

  // Normal fields
  final _detailsController = TextEditingController();
  final _amountController = TextEditingController();
  DateTime? _date;
  String? _purchaseType = 'Cash';
  String? _transactionType;
  String? _upiApp;
  final _transactionIdController = TextEditingController();

  // Recurring fields
  final _recuringNameController = TextEditingController();
  DateTime? _recuringStopDate;
  final _recuringDetailsController = TextEditingController();
  String? _recuringTransactionType;
  String? _recuringUpiApp;
  String _recurringType = 'Monthly';
  List<String> _recuringRenewDaysOfWeek = [];

  List<String> _parseDaysOfWeekList(String? raw) {
    if (raw == null) return [];
    try {
      final parsed = jsonDecode(raw);
      if (parsed is List) {
        return List<String>.from(parsed);
      } else if (parsed is String) {
        return [parsed];
      }
    } catch (_) {
      return [raw];
    }
    return [];
  }

  Future<String?> _uploadFileWeb(String storagePath, Uint8List bytes) async {
    try {
      final mimeType = SupabaseStorageService.inferContentType(storagePath);
      final url = await SupabaseStorageService.uploadFile(
        objectKey: storagePath,
        bytes: bytes,
        contentType: mimeType,
      );
      debugPrint('Web Upload Success! URL: $url');
      return url;
    } catch (e) {
      debugPrint('Web Upload Error: $e');
      if (mounted) {
        ToastService.show('File upload failed: $e', type: ToastType.error);
      }
      rethrow;
    }
  }

  // Date display controllers (read-only, for CustomTextField)
  final _dateDisplayController = TextEditingController();
  final _renewDayController = TextEditingController(text: '1');
  final _stopDateDisplayController = TextEditingController();

  static const List<String> _purchaseTypes = ['Cash', 'Credit'];
  static const List<String> _transactionTypes = [
    'UPI',
    'Cash',
    'NEFT',
    'RTGS',
    'IMPS',
    'Cheque',
    'Auto Debit',
  ];
  static const List<String> _daysOfWeek = [
    'Sunday',
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
  ];
  static const List<String> _recurringTypes = ['Monthly', 'Weekly'];

  // File attachment
  String? _attachedFileName;
  String? _attachedFilePath;
  Uint8List? _attachedFileBytes;

  @override
  void initState() {
    super.initState();
    if (widget.edit && widget.expense != null) {
      final e = widget.expense!;
      _expenceType = (e.recurringExpenseHeaderId != null)
          ? 'Recurring'
          : 'Normal';
      _detailsController.text = e.expenceDetails ?? '';
      _amountController.text = e.expenceAmount?.toString() ?? '';
      _date = e.date;
      if (e.date != null) _dateDisplayController.text = _fmt(e.date);
      _purchaseType = e.purchaseType ?? 'Cash';
      _transactionType = e.transactionType;
      _upiApp = e.upiApp;
      _transactionIdController.text = e.transactionId ?? '';
      if (e.expenceFileUrl != null && e.expenceFileUrl!.isNotEmpty) {
        _attachedFileName = e.expenceFileUrl!.split('/').last;
      }
    }
    if (widget.edit && widget.recurringHeader != null) {
      final h = widget.recurringHeader!;
      _expenceType = 'Recurring';
      _recuringNameController.text = h.recuringName ?? '';
      _amountController.text = h.recuringAmount?.toString() ?? '';
      _recurringType = h.recurringType ?? 'Monthly';
      _recuringRenewDaysOfWeek = _parseDaysOfWeekList(
        h.recuringExpenceRenewDayOfWeek,
      );
      _renewDayController.text =
          h.recuringExpenceRenewDayOfMonth?.toString() ?? '1';
      _recuringStopDate = h.recuringExpenceStopDate;
      if (h.recuringExpenceStopDate != null) {
        if (_recurringType == 'Monthly') {
          _stopDateDisplayController.text = DateFormat(
            'MMMM yyyy',
          ).format(h.recuringExpenceStopDate!);
        } else {
          _stopDateDisplayController.text = _fmt(h.recuringExpenceStopDate!);
        }
      }
      _recuringDetailsController.text = h.recuringExpenceDetails ?? '';
      _recuringTransactionType = h.transactionType;
      _recuringUpiApp = h.upiApp;
      if (h.fileUploadUrl != null && h.fileUploadUrl!.isNotEmpty) {
        _attachedFileName = h.fileUploadUrl!.split('/').last;
      }
    }
  }

  @override
  void dispose() {
    _detailsController.dispose();
    _transactionIdController.dispose();
    _amountController.dispose();
    _dateDisplayController.dispose();
    _recuringNameController.dispose();
    _recuringDetailsController.dispose();
    _renewDayController.dispose();
    _stopDateDisplayController.dispose();
    super.dispose();
  }

  String _fmt(DateTime? d) =>
      d == null ? '' : DateFormat('dd/MM/yyyy').format(d);

  bool _checkHasChanges() {
    if (!widget.edit) {
      return _detailsController.text.isNotEmpty ||
          _amountController.text.isNotEmpty ||
          _date != null ||
          _purchaseType != 'Cash' ||
          _transactionIdController.text.isNotEmpty ||
          _recuringNameController.text.isNotEmpty ||
          _renewDayController.text.isNotEmpty;
    }
    if (widget.recurringHeader != null) {
      final h = widget.recurringHeader!;
      if (_recuringNameController.text.trim() != (h.recuringName ?? '')) {
        return true;
      }
      if (_amountController.text.trim() !=
          (h.recuringAmount?.toString() ?? '')) {
        return true;
      }
      if (_recurringType != (h.recurringType ?? 'Monthly')) return true;
      final dbDays = _parseDaysOfWeekList(h.recuringExpenceRenewDayOfWeek);
      final daysChanged =
          _recuringRenewDaysOfWeek.length != dbDays.length ||
          !_recuringRenewDaysOfWeek.every((day) => dbDays.contains(day));
      if (daysChanged) return true;
      if (_renewDayController.text.trim() !=
          (h.recuringExpenceRenewDayOfMonth?.toString() ?? '1')) {
        return true;
      }
      if (_recuringStopDate != h.recuringExpenceStopDate) return true;
      if (_recuringDetailsController.text.trim() !=
          (h.recuringExpenceDetails ?? '')) {
        return true;
      }
      if (_recuringTransactionType != h.transactionType) return true;
      if (upiAppFor(_recuringTransactionType, _recuringUpiApp) !=
          upiAppFor(h.transactionType, h.upiApp)) {
        return true;
      }

      final originalFile = h.fileUploadUrl;
      if (originalFile != null) {
        if (_attachedFileName == null) return true; // cleared
        if (_attachedFileBytes != null ||
            (_attachedFilePath != null && _attachedFilePath != originalFile)) {
          return true; // changed
        }
      } else {
        if (_attachedFileName != null) return true;
      }
      return false;
    }
    final e = widget.expense!;
    if (_detailsController.text.trim() != (e.expenceDetails ?? '')) return true;
    if (_amountController.text.trim() != (e.expenceAmount?.toString() ?? '')) {
      return true;
    }
    if (_date != e.date) return true;
    if (_purchaseType != e.purchaseType) return true;
    if (_transactionType != e.transactionType) return true;
    if (upiAppFor(_transactionType, _upiApp) !=
        upiAppFor(e.transactionType, e.upiApp)) {
      return true;
    }
    if (_transactionIdController.text.trim() != (e.transactionId ?? '')) {
      return true;
    }

    final originalFile = e.expenceFileUrl;
    if (originalFile != null) {
      if (_attachedFileName == null) return true; // cleared
      if (_attachedFileBytes != null ||
          (_attachedFilePath != null && _attachedFilePath != originalFile)) {
        return true; // changed
      }
    } else {
      if (_attachedFileName != null) return true;
    }
    return false;
  }

  /// Builds FileUploadInfo for the attached file, or null if no file.
  FileUploadInfo? _buildFileUpload(String rowId, {bool isRecurring = false}) {
    if (kIsWeb) {
      if (_attachedFileBytes == null) return null;
    } else {
      if (_attachedFilePath == null) return null;
    }
    final ext = _attachedFileName?.split('.').last.toLowerCase() ?? 'pdf';
    final fieldName = isRecurring ? 'file_upload_url' : 'expence_file_url';
    return FileUploadInfo(
      fieldName: fieldName,
      storagePath:
          'expenses/${rowId}_${DateTime.now().millisecondsSinceEpoch}.$ext',
      file: kIsWeb ? _attachedFileBytes : File(_attachedFilePath!),
      fileExtension: ext,
    );
  }

  Future<void> _pickDate({bool isStop = false}) async {
    final now = DateTime.now();
    final initial = isStop ? (_recuringStopDate ?? now) : (_date ?? now);

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        _date = picked;
        _dateDisplayController.text = _fmt(picked);
      });
    }
  }

  Future<void> _pickStopDate() async {
    final now = DateTime.now();
    final daysToNextMonday = 8 - now.weekday;
    final minDate = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(Duration(days: daysToNextMonday));

    DateTime firstDatePickerDate = minDate;
    if (_recuringStopDate != null && _recuringStopDate!.isBefore(minDate)) {
      firstDatePickerDate = _recuringStopDate!;
    }

    final picked = await showDatePicker(
      context: context,
      initialDate:
          _recuringStopDate != null &&
              _recuringStopDate!.isAfter(firstDatePickerDate)
          ? _recuringStopDate!
          : minDate,
      firstDate: firstDatePickerDate,
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() {
        _recuringStopDate = DateTime(picked.year, picked.month, picked.day);
        _stopDateDisplayController.text = _fmt(picked);
      });
    }
  }

  Future<void> _pickStopMonthYear() async {
    final now = DateTime.now();
    final minMonth = now.month + 1; // next month onwards for current year
    int selectedYear = _recuringStopDate?.year ?? now.year;
    // Clamp initial month: if current year, start from next month
    int selectedMonth =
        _recuringStopDate?.month ??
        (selectedYear == now.year ? (minMonth > 12 ? 1 : minMonth) : 1);
    if (selectedYear == now.year && selectedMonth <= now.month) {
      selectedMonth = minMonth > 12 ? 1 : minMonth;
      if (minMonth > 12) selectedYear = now.year + 1;
    }

    final years = List.generate(11, (i) => now.year + i);
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];

    await showDialog(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final colorScheme = theme.colorScheme;
        return StatefulBuilder(
          builder: (ctx, setS) {
            final availableMonths = selectedYear == now.year
                ? List.generate(12 - now.month, (i) => now.month + 1 + i)
                : List.generate(12, (i) => i + 1);
            // Ensure selectedMonth is valid for the year
            if (!availableMonths.contains(selectedMonth)) {
              selectedMonth = availableMonths.first;
            }
            return Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              backgroundColor: colorScheme.surface,
              child: SizedBox(
                width: 400,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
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
                              Icons.event_busy_outlined,
                              color: colorScheme.primary,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            'Renew Upto',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: CustomDropdown<int>(
                              value: selectedMonth,
                              title: 'Month',
                              hintText: 'Month',
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: availableMonths
                                  .map(
                                    (m) => DropdownMenuItem(
                                      value: m,
                                      child: Text(months[m - 1]),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setS(() => selectedMonth = v);
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: CustomDropdown<int>(
                              value: selectedYear,
                              title: 'Year',
                              hintText: 'Year',
                              fillColor: colorScheme.outline.withValues(
                                alpha: 0.8,
                              ),
                              items: years
                                  .map(
                                    (y) => DropdownMenuItem(
                                      value: y,
                                      child: Text('$y'),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setS(() {
                                    selectedYear = v;
                                  });
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.pop(ctx),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                side: BorderSide(color: colorScheme.outline),
                              ),
                              child: const Text('Cancel'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ElevatedButton(
                              onPressed: () {
                                setState(() {
                                  _recuringStopDate = DateTime(
                                    selectedYear,
                                    selectedMonth,
                                  );
                                  _stopDateDisplayController.text =
                                      '${months[selectedMonth - 1]} $selectedYear';
                                });
                                Navigator.pop(ctx);
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: colorScheme.primary,
                                foregroundColor: colorScheme.onPrimary,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                elevation: 0,
                              ),
                              child: const Text(
                                'Confirm',
                                style: TextStyle(fontWeight: FontWeight.bold),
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

  Future<void> _pickFile() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      allowMultiple: false,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.first;
    if ((file.size) > 3 * 1024 * 1024) {
      if (mounted) {
        ToastService.show(
          'File size must be under 3 MB',
          type: ToastType.error,
        );
      }
      return;
    }
    setState(() {
      _attachedFileName = file.name;
      _attachedFilePath = file.path;
      _attachedFileBytes = file.bytes;
    });
  }

  Future<void> _handleSave() async {
    if (!Globals.checkInternetWithToast()) return;
    if (!_formKey.currentState!.validate()) {
      ToastService.show(
        'Please fill all required fields',
        type: ToastType.error,
      );
      return;
    }
    if (widget.edit && !_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }

    // A recurring expense only creates its header here; the entries for
    // already-passed dates are checked below, right before they are added.
    if (!widget.edit && _expenceType != 'Recurring') {
      if (!await SubscriptionGuard.ensureCanAddExpense(date: _date)) return;
    }

    // A newly attached receipt has to fit in the plan's storage.
    final newUpload = _buildFileUpload('storage-check');
    if (newUpload != null &&
        !await SubscriptionGuard.ensureStorageForUploads([newUpload])) {
      return;
    }

    setState(() => _isSaving = true);
    try {
      final firmId = Globals.firmDetails?.id;
      if (firmId == null) throw Exception('Firm ID not found');
      final permission = await userPermission('accounts_expenses');
      final user = Globals.userDetails;
      final isAdmin =
          user?.admin == true ||
          user?.adminAdvocate == true ||
          user?.designationId == null;
      if (!mounted) return;

      if (_expenceType == 'Recurring') {
        await _saveRecurring(firmId, permission, user, isAdmin);
      } else {
        await _saveNormal(firmId, permission, user, isAdmin);
      }
    } catch (e) {
      if (!mounted) return;
      ToastService.show('Failed to save: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _saveNormal(
    String firmId,
    Permission permission,
    dynamic user,
    bool isAdmin,
  ) async {
    final id = widget.expense?.id ?? const Uuid().v4();

    // Detect a Credit → Cash flip in edit mode so we can warn the user
    // before wiping their existing credit payment history. The same
    // boolean gates the `credit_payment_history: null` write below so the
    // two stay in sync.
    final isFlippingCreditToCash =
        widget.edit &&
        widget.expense?.purchaseType == 'Credit' &&
        _purchaseType == 'Cash';
    final hasPaymentHistory =
        (widget.expense?.creditPaymentHistory ?? '').isNotEmpty;

    if (isFlippingCreditToCash && hasPaymentHistory) {
      if (!mounted) return;
      final confirmed = await ConfirmationDialog.show(
        context: context,
        title: 'Change Payment Type?',
        message:
            'You are changing your expense payment type from Credit to Cash. '
            'All payment history will be erased and credit_payment_history '
            'will be cleared. This action cannot be undone.',
        confirmText: 'Confirm Change',
        cancelText: 'Keep as Credit',
        isDestructive: true,
        icon: Icons.warning_amber_rounded,
        onConfirm: () {},
      );
      if (!mounted) return;
      if (confirmed != true) {
        // Revert the dropdown so the UI reflects the user's choice to
        // keep the history. Returning early skips the sync/approval path.
        setState(() => _purchaseType = 'Credit');
        return;
      }
    }

    // Strip time from date
    final dateOnly = _date != null
        ? DateTime(_date!.year, _date!.month, _date!.day)
        : null;

    final fileUpload = _buildFileUpload(id);
    String? publicUrl;

    double? fileSize;
    if (kIsWeb && _attachedFileBytes != null && fileUpload != null) {
      publicUrl = await _uploadFileWeb(
        fileUpload.storagePath,
        _attachedFileBytes!,
      );
      fileSize = _attachedFileBytes!.lengthInBytes.toDouble();
    } else {
      if (fileUpload != null) {
        publicUrl = SupabaseStorageService.getObjectUrl(fileUpload.storagePath);
        if (!kIsWeb && _attachedFilePath != null) {
          fileSize = File(_attachedFilePath!).lengthSync().toDouble();
        }
      } else {
        publicUrl = _attachedFileName != null
            ? (widget.edit ? widget.expense?.expenceFileUrl : null)
            : null;
      }
    }

    final data = {
      'id': id,
      'expence_details': _detailsController.text.trim(),
      'expence_amount': double.tryParse(_amountController.text.trim()),
      'date': dateOnly?.toIso8601String(),
      'purchase_type': _purchaseType,
      'payment_amount': _purchaseType == 'Cash'
          ? double.tryParse(_amountController.text.trim())
          : null,
      'transaction_type': _transactionType,
      // Transaction ID / UPI app only apply to cash-type payments (the
      // fields are hidden for Credit purchases).
      'transaction_id':
          _purchaseType == 'Cash' &&
              _transactionType != 'Cash' &&
              _transactionIdController.text.trim().isNotEmpty
          ? _transactionIdController.text.trim()
          : null,
      'upi_app': _purchaseType == 'Cash'
          ? upiAppFor(_transactionType, _upiApp)
          : null,
      'expence_file_url': publicUrl,
      'expence_file_url_size': ?fileSize,
      'firm_id': firmId,
      // Credit → Cash flip wipes the history. Same `data` map flows into
      // both the direct sync and the global_approval `new_data` payload,
      // so clearing it here covers both write paths.
      // NOTE: column is NOT NULL on the server, so the sentinel has to be
      // a non-null value — `null` would violate 23502. The column is a
      // `jsonb` that stores a JSON-encoded list, so the correct wipe is an
      // empty array, not an empty string. `jsonEncode([])` writes `[]`
      // which round-trips through every JSON decoder in the app
      // (e.g. `add_or_edit_payment.dart._decodeHistory`).
      if (isFlippingCreditToCash) 'credit_payment_history': jsonEncode([]),
    };

    final fileList = (kIsWeb || fileUpload == null) ? null : [fileUpload];

    if (widget.edit) {
      if (isAdmin ||
          (permission.hasCanUpdate && !permission.hasUpdateNeedsApproval)) {
        if (!mounted) return;
        await LocalToCloud.syncData(
          context: context,
          ops: [
            SyncOp(
              tableName: 'expenses',
              type: SyncType.update,
              description: 'Updated expense',
              data: data,
              files: fileList,
              // Receipt removed without a replacement → delete the old file.
              clearFiles: _attachedFileName == null
                  ? ['expence_file_url']
                  : null,
            ),
          ],
          onPop: () {
            ToastService.show('Expense updated successfully');
            widget.onCreated();
          },
        );
      } else if (permission.hasCanUpdate && permission.hasUpdateNeedsApproval) {
        await _sendApproval(
          firmId: firmId,
          user: user,
          approvalType: 'Update',
          rowId: id,
          description: 'Expense Update Request',
          newData: data,
          oldData: {
            'id': widget.expense?.id,
            'expence_details': widget.expense?.expenceDetails,
            'expence_amount': widget.expense?.expenceAmount,
            'firm_id': widget.expense?.firmId,
          },
        );
      }
    } else {
      final needsApproval =
          !isAdmin &&
          permission.hasCanCreate &&
          permission.hasCreateNeedsApproval;
      if (needsApproval) {
        await _sendApproval(
          firmId: firmId,
          user: user,
          approvalType: 'Insert',
          rowId: id,
          description: 'New Expense Request',
          newData: data,
        );
      } else {
        if (!mounted) return;
        await LocalToCloud.syncData(
          context: context,
          ops: [
            SyncOp(
              tableName: 'expenses',
              type: SyncType.insert,
              description: 'Created expense',
              data: data,
              files: fileList,
            ),
          ],
          onPop: () {
            ToastService.show('Expense added successfully');
            widget.onCreated();
          },
        );
      }
    }
  }

  Future<void> _saveRecurring(
    String firmId,
    Permission permission,
    dynamic user,
    bool isAdmin,
  ) async {
    if (_recuringNameController.text.trim().isEmpty) {
      ToastService.show('Please enter recurring name');
      return;
    }
    if (_amountController.text.trim().isEmpty) {
      ToastService.show('Please enter amount');
      return;
    }
    if (_recurringType == 'Weekly' && _recuringRenewDaysOfWeek.isEmpty) {
      ToastService.show('Please select renew day of week');
      return;
    }
    if (_recuringStopDate == null) {
      ToastService.show('Please select Renew Upto date', type: ToastType.error);
      return;
    }

    final renewDay = int.tryParse(_renewDayController.text.trim()) ?? 1;

    // --- EDIT path ---
    if (widget.edit && widget.recurringHeader != null) {
      final fileUpload = _buildFileUpload(
        widget.recurringHeader!.id,
        isRecurring: true,
      );
      String? publicUrl;

      double? headerWebFileSize;
      if (kIsWeb && _attachedFileBytes != null && fileUpload != null) {
        publicUrl = await _uploadFileWeb(
          fileUpload.storagePath,
          _attachedFileBytes!,
        );
        headerWebFileSize = _attachedFileBytes!.lengthInBytes.toDouble();
      } else {
        publicUrl = fileUpload != null
            ? SupabaseStorageService.getObjectUrl(fileUpload.storagePath)
            : (_attachedFileName != null
                  ? widget.recurringHeader!.fileUploadUrl
                  : null);
      }

      final data = {
        'id': widget.recurringHeader!.id,
        'recuring_name': _recuringNameController.text.trim(),
        'recuring_expence_renew_day_of_month': _recurringType == 'Monthly'
            ? renewDay
            : null,
        'recuring_expence_stop_date': _recuringStopDate?.toIso8601String(),
        'recuring_expence_details':
            _recuringDetailsController.text.trim().isEmpty
            ? null
            : _recuringDetailsController.text.trim(),
        'recuring_amount': double.tryParse(_amountController.text.trim()),
        'recurring_type': _recurringType,
        'recuring_expence_renew_day_of_week': _recurringType == 'Weekly'
            ? _recuringRenewDaysOfWeek
            : null,
        'transaction_type': _recuringTransactionType,
        'upi_app': upiAppFor(_recuringTransactionType, _recuringUpiApp),
        'file_upload_url': publicUrl,
        'file_upload_url_size': headerWebFileSize,
        'firm_id': firmId,
      };
      if (isAdmin ||
          (permission.hasCanUpdate && !permission.hasUpdateNeedsApproval)) {
        if (!mounted) return;
        await LocalToCloud.syncData(
          context: context,
          ops: [
            SyncOp(
              tableName: 'recurring_expense_header',
              type: SyncType.update,
              description: 'Updated recurring expense',
              data: data,
              files: (kIsWeb || fileUpload == null) ? null : [fileUpload],
              clearFiles: _attachedFileName == null
                  ? ['file_upload_url']
                  : null,
            ),
          ],
          onPop: () {
            ToastService.show('Recurring expense updated successfully');
            widget.onCreated();
          },
        );
      } else if (permission.hasCanUpdate && permission.hasUpdateNeedsApproval) {
        await _sendApproval(
          firmId: firmId,
          user: user,
          approvalType: 'Update',
          rowId: widget.recurringHeader!.id,
          description: 'Recurring Expense Update Request',
          newData: data,
          tableName: 'recurring_expense_header',
          oldData: {
            'id': widget.recurringHeader!.id,
            'recuring_name': widget.recurringHeader!.recuringName,
            'firm_id': widget.recurringHeader!.firmId,
          },
        );
      }
      return;
    }

    // --- INSERT path ---
    final headerId = const Uuid().v4();
    final needsApproval =
        !isAdmin &&
        permission.hasCanCreate &&
        permission.hasCreateNeedsApproval;

    final headerFileUpload = _buildFileUpload(headerId, isRecurring: true);
    String? headerPublicUrl;

    double? headerInsertWebFileSize;
    if (kIsWeb && _attachedFileBytes != null && headerFileUpload != null) {
      headerPublicUrl = await _uploadFileWeb(
        headerFileUpload.storagePath,
        _attachedFileBytes!,
      );
      headerInsertWebFileSize = _attachedFileBytes!.lengthInBytes.toDouble();
    } else {
      headerPublicUrl = headerFileUpload != null
          ? SupabaseStorageService.getObjectUrl(headerFileUpload.storagePath)
          : null;
    }

    final headerData = {
      'id': headerId,
      'recuring_name': _recuringNameController.text.trim(),
      'recuring_expence_renew_day_of_month': _recurringType == 'Monthly'
          ? renewDay
          : null,
      'recuring_expence_stop_date': _recuringStopDate?.toIso8601String(),
      'recuring_expence_details': _recuringDetailsController.text.trim().isEmpty
          ? null
          : _recuringDetailsController.text.trim(),
      'recuring_amount': double.tryParse(_amountController.text.trim()),
      'file_upload_url': headerPublicUrl,
      'file_upload_url_size': headerInsertWebFileSize,
      'recurring_type': _recurringType,
      'recuring_expence_renew_day_of_week': _recurringType == 'Weekly'
          ? _recuringRenewDaysOfWeek
          : null,
      'transaction_type': _recuringTransactionType,
      'upi_app': upiAppFor(_recuringTransactionType, _recuringUpiApp),
      'firm_id': firmId,
    };

    final headerFileList = (kIsWeb || headerFileUpload == null)
        ? null
        : [headerFileUpload];
    final today = DateTime.now();
    bool showPrompt = false;
    String promptTitle = '';
    String promptMessage = '';
    DateTime? firstExpenseDate;
    List<DateTime> weeklyPassedDates = [];

    if (_recurringType == 'Monthly') {
      showPrompt = renewDay < today.day;
      promptTitle = 'Add This Month\'s Expense?';
      promptMessage =
          'The renew day ($renewDay) has already passed this month (today is ${today.day}). Do you want to add this month\'s expense entry now?';
      firstExpenseDate = DateTime(today.year, today.month, renewDay);
    } else if (_recurringType == 'Weekly') {
      // Find all passed days this week
      final passedDays = _recuringRenewDaysOfWeek.where((day) {
        final dayIndex = _daysOfWeek.indexOf(day);
        final targetWeekday = dayIndex == 0 ? 7 : dayIndex;
        return targetWeekday < today.weekday;
      }).toList();
      showPrompt = passedDays.isNotEmpty;
      promptTitle = 'Add This Week\'s Expense?';
      promptMessage =
          'Some renew days (${passedDays.join(', ')}) have already passed this week (today is ${_daysOfWeek[today.weekday % 7]}). Do you want to add this week\'s expense entry now?';
      weeklyPassedDates = passedDays.map((day) {
        final dayIndex = _daysOfWeek.indexOf(day);
        final targetWeekday = dayIndex == 0 ? 7 : dayIndex;
        final diff = targetWeekday - today.weekday;
        return DateTime(today.year, today.month, today.day + diff);
      }).toList();
      if (weeklyPassedDates.isNotEmpty) {
        firstExpenseDate = weeklyPassedDates.reduce(
          (a, b) => a.isAfter(b) ? a : b,
        );
      }
    }

    // Build the list of expense-entry data maps for passed dates
    final amount = double.tryParse(_amountController.text.trim());
    Map<String, dynamic> expenseEntry(DateTime date) => {
      'id': const Uuid().v4(),
      'expence_details': _recuringNameController.text.trim(),
      'expence_amount': amount,
      'payment_amount': amount,
      'date': date.toIso8601String(),
      'recurring_expense_header_id': headerId,
      'transaction_type': _recuringTransactionType,
      'upi_app': upiAppFor(_recuringTransactionType, _recuringUpiApp),
      'expence_file_url': headerPublicUrl,
      'firm_id': firmId,
    };
    final List<Map<String, dynamic>> passedExpenses = _recurringType == 'Weekly'
        ? weeklyPassedDates.map(expenseEntry).toList()
        : (firstExpenseDate != null && showPrompt
              ? [expenseEntry(firstExpenseDate)]
              : []);

    if (needsApproval) {
      // Ask whether to include passed expenses in the approval request
      bool includePassed = false;
      if (showPrompt && passedExpenses.isNotEmpty) {
        if (!mounted) return;
        final confirmed = await ConfirmationDialog.show(
          context: context,
          title: promptTitle,
          message: promptMessage,
          confirmText: 'Yes, Add',
          isDestructive: false,
          icon: Icons.add_circle_outline_rounded,
          onConfirm: () {},
        );
        if (!mounted) return;
        includePassed = confirmed == true;
      }
      await _sendApproval(
        firmId: firmId,
        user: user,
        approvalType: 'Insert',
        rowId: headerId,
        description: 'New Recurring Expense Request',
        tableName: 'recurring_expense_header',
        newData: {
          ...headerData,
          if (includePassed) '_recurring_expenses': passedExpenses,
        },
      );
      return;
    }

    if (showPrompt) {
      if (!mounted) return;
      final confirmed = await ConfirmationDialog.show(
        context: context,
        title: promptTitle,
        message: promptMessage,
        confirmText: 'Yes, Add',
        isDestructive: false,
        icon: Icons.add_circle_outline_rounded,
        onConfirm: () {},
      );

      if (!mounted) return;

      if (confirmed == true && passedExpenses.isNotEmpty) {
        final dates = passedExpenses
            .map((e) => DateTime.tryParse(e['date'] as String? ?? ''))
            .whereType<DateTime>()
            .toList();
        if (!await SubscriptionGuard.ensureCanAddExpenses(dates)) return;
        if (!mounted) return;
      }

      final ops = [
        SyncOp(
          tableName: 'recurring_expense_header',
          type: SyncType.insert,
          description: 'Created recurring header',
          data: headerData,
          files: headerFileList,
        ),
        if (confirmed == true)
          ...passedExpenses.map(
            (data) => SyncOp(
              tableName: 'expenses',
              type: SyncType.insert,
              description: 'Created recurring expense entry',
              data: data,
            ),
          ),
      ];

      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        popOnSuccess: false,
      );
    } else {
      // No confirmation needed — just insert the header
      if (!mounted) return;
      await LocalToCloud.syncData(
        context: context,
        ops: [
          SyncOp(
            tableName: 'recurring_expense_header',
            type: SyncType.insert,
            description: 'Created recurring header',
            data: headerData,
            files: headerFileList,
          ),
        ],
        popOnSuccess: false,
      );
    }

    if (mounted) {
      ToastService.show('Recurring expense added successfully');
      widget.onCreated();
    }
  }

  Future<void> _sendApproval({
    required String firmId,
    required dynamic user,
    required String approvalType,
    required String rowId,
    required String description,
    required Map<String, dynamic> newData,
    Map<String, dynamic>? oldData,
    String tableName = 'expenses',
  }) async {
    final enrichedData = Map<String, dynamic>.from(newData);
    List<FileUploadInfo>? files;

    final isRecurringHeader = tableName == 'recurring_expense_header';
    final fileUpload = _buildFileUpload(rowId, isRecurring: isRecurringHeader);
    if (fileUpload != null) {
      if (kIsWeb && _attachedFileBytes != null) {
        final existingUrl = newData[fileUpload.fieldName];
        if (existingUrl == null || (existingUrl as String).isEmpty) {
          final publicUrl = await _uploadFileWeb(
            fileUpload.storagePath,
            _attachedFileBytes!,
          );
          if (publicUrl != null) {
            enrichedData[fileUpload.fieldName] = publicUrl;
            enrichedData['${fileUpload.fieldName}_size'] = _attachedFileBytes!
                .lengthInBytes
                .toDouble();
          }
        }
      } else {
        files = [fileUpload];
        final publicUrl = SupabaseStorageService.getObjectUrl(
          fileUpload.storagePath,
        );
        enrichedData[fileUpload.fieldName] = publicUrl;
        if (!kIsWeb && _attachedFilePath != null) {
          enrichedData['${fileUpload.fieldName}_size'] = File(
            _attachedFilePath!,
          ).lengthSync().toDouble();
        }
      }
    }

    final approvalOp = SyncOp(
      tableName: 'global_approval',
      type: SyncType.insert,
      description: 'Sent $description for approval',
      files: files,
      data: {
        'id': const Uuid().v4(),
        'description': description,
        'approval_type': approvalType,
        'status': 'Pending',
        'action_by': user!.id,
        'firm_id': firmId,
        'table_name': tableName,
        'update_or_delete_row_id': rowId,
        'new_data': jsonEncode(enrichedData),
        if (oldData != null) 'old_data': jsonEncode(oldData),
      },
    );
    final recipientIds = await getApprovalRecipients('accounts_expenses');
    final ops = [approvalOp];
    if (recipientIds.isNotEmpty) {
      ops.add(
        SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          description: 'Approval notification',
          data: {
            'id': const Uuid().v4(),
            'title': description,
            'text':
                'A request for "$description" has been submitted by ${user.name ?? 'Employee'}.',
            'route_page': 'notifications',
            'send_to': jsonEncode(recipientIds),
          },
        ),
      );
    }
    if (mounted) {
      await LocalToCloud.syncData(
        context: context,
        ops: ops,
        onPop: () {
          ToastService.show('Approval request sent successfully');
          widget.onCreated();
        },
      );
    }
  }

  void _onClose() {
    if (!_checkHasChanges()) {
      Navigator.pop(context);
      return;
    }
    ConfirmationDialog.show(
      context: context,
      title: 'Discard Changes?',
      message:
          'Are you sure you want to discard? All entered data will be lost.',
      confirmText: 'Discard',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () => Navigator.pop(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isWideLayout = !AppBreakpoints.isCompact(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onClose();
      },
      child: SafeArea(
        child: Container(
          width: isWideLayout ? 500 : double.infinity,
          constraints: BoxConstraints(
            maxWidth: isWideLayout ? 500 : double.infinity,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: isWideLayout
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
                            widget.edit
                                ? Icons.edit_outlined
                                : Icons.add_rounded,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          widget.edit
                              ? (widget.recurringHeader != null
                                    ? 'Edit Recurring Expense'
                                    : 'Edit Expense')
                              : 'New Expense',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: _onClose,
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
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Expense Type Toggle
                        if (!widget.edit) ...[
                          Row(
                            children: ['Normal', 'Recurring'].map((type) {
                              final selected = _expenceType == type;
                              return Expanded(
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    onTap: () =>
                                        setState(() => _expenceType = type),
                                    child: Container(
                                      margin: EdgeInsets.only(
                                        right: type == 'Normal' ? 8 : 0,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 12,
                                      ),
                                      decoration: BoxDecoration(
                                        color: selected
                                            ? colorScheme.primary
                                            : colorScheme.outline.withValues(
                                                alpha: 0.3,
                                              ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            type == 'Normal'
                                                ? Icons.receipt_outlined
                                                : Icons.repeat_rounded,
                                            size: 16,
                                            color: selected
                                                ? colorScheme.onPrimary
                                                : colorScheme.onSurface,
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            type,
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: selected
                                                      ? colorScheme.onPrimary
                                                      : colorScheme.onSurface,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 20),
                        ],

                        if (_expenceType == 'Normal') ...[
                          SectionCard(
                            title: 'Expense Details',
                            icon: Icons.receipt_outlined,
                            children: [
                              CustomDropdown<String>(
                                value: _purchaseType,
                                title: 'Purchase Type',
                                hintText: 'Select purchase type',
                                isRequired: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                items: _purchaseTypes
                                    .map(
                                      (e) => DropdownMenuItem(
                                        value: e,
                                        child: Text(e),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) =>
                                    setState(() => _purchaseType = v),
                              ),
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _detailsController,
                                title: 'Description',
                                hintText: 'Enter expense description',
                                isRequired: true,
                                minLines: 3,
                                maxLines: 5,
                                capitalization: TextCapitalization.sentences,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _amountController,
                                title: 'Amount (₹)',
                                hintText: 'Enter amount',
                                isRequired: true,
                                isOnlyNumber: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _dateDisplayController,
                                title: 'Date',
                                hintText: 'Select date',
                                isRequired: true,
                                readOnly: true,
                                showLeadingIcon: true,
                                leadingIcon: Icons.calendar_today_outlined,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                onTap: () => _pickDate(),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          SectionCard(
                            title: 'Classification',
                            icon: Icons.category_outlined,
                            children: [
                              if (_purchaseType == 'Cash') ...[
                                CustomDropdown<String>(
                                  value: _transactionType,
                                  title: 'Transaction Type',
                                  hintText: 'Select transaction type',
                                  isRequired: true,
                                  fillColor: colorScheme.outline.withValues(
                                    alpha: 0.8,
                                  ),
                                  items: _transactionTypes
                                      .map(
                                        (e) => DropdownMenuItem(
                                          value: e,
                                          child: Text(e),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (v) => setState(() {
                                    _transactionType = v;
                                    if (v != kUpiTransactionType) {
                                      _upiApp = null;
                                    }
                                  }),
                                ),
                                const SizedBox(height: 16),
                                if (_transactionType ==
                                    kUpiTransactionType) ...[
                                  CustomDropdown<String>(
                                    value: _upiApp,
                                    title: 'UPI App',
                                    hintText: 'Select UPI app',
                                    fillColor: colorScheme.outline.withValues(
                                      alpha: 0.8,
                                    ),
                                    items: kUpiApps
                                        .map(
                                          (e) => DropdownMenuItem(
                                            value: e,
                                            child: Text(e),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: (v) =>
                                        setState(() => _upiApp = v),
                                  ),
                                  const SizedBox(height: 16),
                                ],
                                // A physical cash payment has no transaction ID.
                                if (_transactionType != 'Cash') ...[
                                  CustomTextField(
                                    controller: _transactionIdController,
                                    title: 'Transaction ID',
                                    hintText: 'Enter transaction ID (optional)',
                                    fillColor: colorScheme.outline.withValues(
                                      alpha: 0.8,
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                  const SizedBox(height: 16),
                                ],
                              ],
                              // Attachment
                              RichText(
                                text: TextSpan(
                                  text: 'Attachment',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.7,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              GestureDetector(
                                onTap: _pickFile,
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: SizedBox(
                                    height: isWideLayout ? 35 : 40,
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colorScheme.outline.withValues(
                                          alpha: 0.8,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            _attachedFileName != null
                                                ? Icons.attach_file_rounded
                                                : Icons.upload_file_outlined,
                                            size: 18,
                                            color: colorScheme.primary,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              _attachedFileName ??
                                                  'Attach PDF, JPG or PNG (max 3 MB)',
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                    color:
                                                        _attachedFileName !=
                                                            null
                                                        ? colorScheme.onSurface
                                                        : colorScheme.onSurface
                                                              .withValues(
                                                                alpha: 0.5,
                                                              ),
                                                  ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (_attachedFileName != null)
                                            GestureDetector(
                                              onTap: () => setState(() {
                                                _attachedFileName = null;
                                                _attachedFilePath = null;
                                                _attachedFileBytes = null;
                                              }),
                                              child: Icon(
                                                Icons.close_rounded,
                                                size: 18,
                                                color: colorScheme.error,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ] else ...[
                          SectionCard(
                            title: 'Recurring Details',
                            icon: Icons.repeat_rounded,
                            children: [
                              CustomTextField(
                                controller: _recuringNameController,
                                title: 'Recurring Name',
                                hintText: 'Enter recurring expense name',
                                isRequired: true,
                                capitalization: TextCapitalization.words,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _amountController,
                                title: 'Recurring Amount (₹)',
                                hintText: 'Enter amount',
                                isRequired: true,
                                isOnlyNumber: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                              const SizedBox(height: 16),
                              CustomDropdown<String>(
                                value: _recurringType,
                                title: 'Recurring Type',
                                hintText: 'Select recurring type',
                                isRequired: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                items: _recurringTypes
                                    .map(
                                      (e) => DropdownMenuItem(
                                        value: e,
                                        child: Text(e),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() {
                                      _recurringType = v;
                                      _recuringStopDate = null;
                                      _stopDateDisplayController.clear();
                                    });
                                  }
                                },
                              ),
                              const SizedBox(height: 16),
                              if (_recurringType == 'Monthly') ...[
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Renew Day of Month
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          RichText(
                                            text: TextSpan(
                                              text: 'Renew Day of Month',
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.bold,
                                                    color: colorScheme.onSurface
                                                        .withValues(alpha: 0.7),
                                                  ),
                                              children: const [
                                                TextSpan(
                                                  text: ' *',
                                                  style: TextStyle(
                                                    color: Colors.red,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          SizedBox(
                                            height: isWideLayout ? 35 : 40,
                                            child: TextFormField(
                                              selectAllOnFocus: false,
                                              controller: _renewDayController,
                                              keyboardType:
                                                  TextInputType.number,
                                              inputFormatters: [
                                                FilteringTextInputFormatter
                                                    .digitsOnly,
                                                LengthLimitingTextInputFormatter(
                                                  2,
                                                ),
                                              ],
                                              textAlignVertical:
                                                  TextAlignVertical.center,
                                              style: theme.textTheme.bodyMedium,
                                              cursorColor: colorScheme.primary,
                                              autovalidateMode: AutovalidateMode
                                                  .onUserInteraction,
                                              validator: (v) {
                                                final n = int.tryParse(v ?? '');
                                                if (n == null ||
                                                    n < 1 ||
                                                    n > 30) {
                                                  return '';
                                                }
                                                return null;
                                              },
                                              onChanged: (v) {
                                                final n = int.tryParse(v);
                                                if (n != null) {
                                                  if (n < 1) {
                                                    _renewDayController.text =
                                                        '1';
                                                    _renewDayController
                                                            .selection =
                                                        TextSelection.collapsed(
                                                          offset: 1,
                                                        );
                                                  } else if (n > 30) {
                                                    _renewDayController.text =
                                                        '30';
                                                    _renewDayController
                                                            .selection =
                                                        TextSelection.collapsed(
                                                          offset: 2,
                                                        );
                                                  }
                                                }
                                                setState(() {});
                                              },
                                              decoration: InputDecoration(
                                                isDense: true,
                                                filled: true,
                                                fillColor: colorScheme.outline
                                                    .withValues(alpha: 0.8),
                                                hintText: '1–30',
                                                hintStyle: TextStyle(
                                                  color: colorScheme.onSurface
                                                      .withValues(alpha: 0.5),
                                                  fontSize: 14,
                                                ),
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 10,
                                                    ),
                                                suffixIcon: Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        right: 8,
                                                      ),
                                                  child: Column(
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .center,
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      MouseRegion(
                                                        cursor:
                                                            SystemMouseCursors
                                                                .click,
                                                        child: GestureDetector(
                                                          onTap: () {
                                                            final cur =
                                                                int.tryParse(
                                                                  _renewDayController
                                                                      .text,
                                                                ) ??
                                                                1;
                                                            final next =
                                                                cur < 30
                                                                ? cur + 1
                                                                : 30;
                                                            _renewDayController
                                                                .text = next
                                                                .toString();
                                                            setState(() {});
                                                          },
                                                          child: SizedBox(
                                                            height: 16,
                                                            child: Icon(
                                                              Icons
                                                                  .keyboard_arrow_up_rounded,
                                                              size: 16,
                                                              color: colorScheme
                                                                  .onSurface,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                      MouseRegion(
                                                        cursor:
                                                            SystemMouseCursors
                                                                .click,
                                                        child: GestureDetector(
                                                          onTap: () {
                                                            final cur =
                                                                int.tryParse(
                                                                  _renewDayController
                                                                      .text,
                                                                ) ??
                                                                1;
                                                            final next = cur > 1
                                                                ? cur - 1
                                                                : 1;
                                                            _renewDayController
                                                                .text = next
                                                                .toString();
                                                            setState(() {});
                                                          },
                                                          child: SizedBox(
                                                            height: 16,
                                                            child: Icon(
                                                              Icons
                                                                  .keyboard_arrow_down_rounded,
                                                              size: 16,
                                                              color: colorScheme
                                                                  .onSurface,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                suffixIconConstraints:
                                                    const BoxConstraints(
                                                      minHeight: 35,
                                                      maxHeight: 35,
                                                    ),
                                                errorStyle: const TextStyle(
                                                  height: 0,
                                                  fontSize: 0,
                                                  color: Colors.transparent,
                                                ),
                                                errorBorder: OutlineInputBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                  borderSide: const BorderSide(
                                                    color: Colors.red,
                                                  ),
                                                ),
                                                focusedErrorBorder:
                                                    OutlineInputBorder(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            10,
                                                          ),
                                                      borderSide:
                                                          const BorderSide(
                                                            color: Colors.red,
                                                          ),
                                                    ),
                                                border: InputBorder.none,
                                                enabledBorder:
                                                    OutlineInputBorder(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            10,
                                                          ),
                                                      borderSide:
                                                          BorderSide.none,
                                                    ),
                                                focusedBorder:
                                                    OutlineInputBorder(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            10,
                                                          ),
                                                      borderSide:
                                                          BorderSide.none,
                                                    ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    // Stop Date
                                    Expanded(
                                      child: CustomTextField(
                                        controller: _stopDateDisplayController,
                                        title: 'Renew Upto',
                                        hintText: 'Select',
                                        readOnly: true,
                                        isRequired: true,
                                        showLeadingIcon: true,
                                        leadingIcon: Icons.event_busy_outlined,
                                        fillColor: colorScheme.outline
                                            .withValues(alpha: 0.8),
                                        onTap: _pickStopMonthYear,
                                        suffix: _recuringStopDate != null
                                            ? MouseRegion(
                                                cursor:
                                                    SystemMouseCursors.click,
                                                child: GestureDetector(
                                                  onTap: () => setState(() {
                                                    _recuringStopDate = null;
                                                    _stopDateDisplayController
                                                        .clear();
                                                  }),
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                          right: 8,
                                                        ),
                                                    child: Icon(
                                                      Icons.close_rounded,
                                                      size: 16,
                                                      color: colorScheme
                                                          .onSurfaceVariant,
                                                    ),
                                                  ),
                                                ),
                                              )
                                            : null,
                                      ),
                                    ),
                                  ],
                                ),
                              ] else if (_recurringType == 'Weekly') ...[
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Renew Day of Week (Multi-select)
                                    Expanded(
                                      child: MultiSelectDropdown<String>(
                                        selectedValues:
                                            _recuringRenewDaysOfWeek,
                                        title: 'Renew Day of Week',
                                        hintText: 'Select days of week',
                                        isRequired: true,
                                        fillColor: colorScheme.outline
                                            .withValues(alpha: 0.8),
                                        displayStringForOption: (day) => day,
                                        items: _daysOfWeek
                                            .map(
                                              (e) => DropdownMenuItem(
                                                value: e,
                                                child: Text(e),
                                              ),
                                            )
                                            .toList(),
                                        onChanged: (v) => setState(
                                          () => _recuringRenewDaysOfWeek = v,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    // Stop Date
                                    Expanded(
                                      child: CustomTextField(
                                        controller: _stopDateDisplayController,
                                        title: 'Renew Upto',
                                        hintText: 'Select',
                                        readOnly: true,
                                        isRequired: true,
                                        showLeadingIcon: true,
                                        leadingIcon: Icons.event_busy_outlined,
                                        fillColor: colorScheme.outline
                                            .withValues(alpha: 0.8),
                                        onTap: _pickStopDate,
                                        suffix: _recuringStopDate != null
                                            ? MouseRegion(
                                                cursor:
                                                    SystemMouseCursors.click,
                                                child: GestureDetector(
                                                  onTap: () => setState(() {
                                                    _recuringStopDate = null;
                                                    _stopDateDisplayController
                                                        .clear();
                                                  }),
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                          right: 8,
                                                        ),
                                                    child: Icon(
                                                      Icons.close_rounded,
                                                      size: 16,
                                                      color: colorScheme
                                                          .onSurfaceVariant,
                                                    ),
                                                  ),
                                                ),
                                              )
                                            : null,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              const SizedBox(height: 16),
                              CustomTextField(
                                controller: _recuringDetailsController,
                                title: 'Details',
                                hintText: 'Enter details (optional)',
                                minLines: 3,
                                maxLines: 5,
                                capitalization: TextCapitalization.sentences,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          SectionCard(
                            title: 'Payment',
                            icon: Icons.payments_outlined,
                            children: [
                              CustomDropdown<String>(
                                value: _recuringTransactionType,
                                title: 'Transaction Type',
                                hintText: 'Select transaction type',
                                isRequired: true,
                                fillColor: colorScheme.outline.withValues(
                                  alpha: 0.8,
                                ),
                                items: _transactionTypes
                                    .map(
                                      (e) => DropdownMenuItem(
                                        value: e,
                                        child: Text(e),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) => setState(() {
                                  _recuringTransactionType = v;
                                  if (v != kUpiTransactionType) {
                                    _recuringUpiApp = null;
                                  }
                                }),
                              ),
                              const SizedBox(height: 16),
                              if (_recuringTransactionType ==
                                  kUpiTransactionType) ...[
                                CustomDropdown<String>(
                                  value: _recuringUpiApp,
                                  title: 'UPI App',
                                  hintText: 'Select UPI app',
                                  fillColor: colorScheme.outline.withValues(
                                    alpha: 0.8,
                                  ),
                                  items: kUpiApps
                                      .map(
                                        (e) => DropdownMenuItem(
                                          value: e,
                                          child: Text(e),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (v) =>
                                      setState(() => _recuringUpiApp = v),
                                ),
                                const SizedBox(height: 16),
                              ],
                              RichText(
                                text: TextSpan(
                                  text: 'Attachment',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.7,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              GestureDetector(
                                onTap: _pickFile,
                                child: MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: SizedBox(
                                    height: isWideLayout ? 35 : 40,
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colorScheme.outline.withValues(
                                          alpha: 0.8,
                                        ),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            _attachedFileName != null
                                                ? Icons.attach_file_rounded
                                                : Icons.upload_file_outlined,
                                            size: 18,
                                            color: colorScheme.primary,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              _attachedFileName ??
                                                  'Attach PDF, JPG or PNG (max 3 MB)',
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                    color:
                                                        _attachedFileName !=
                                                            null
                                                        ? colorScheme.onSurface
                                                        : colorScheme.onSurface
                                                              .withValues(
                                                                alpha: 0.5,
                                                              ),
                                                  ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (_attachedFileName != null)
                                            GestureDetector(
                                              onTap: () => setState(() {
                                                _attachedFileName = null;
                                                _attachedFilePath = null;
                                                _attachedFileBytes = null;
                                              }),
                                              child: Icon(
                                                Icons.close_rounded,
                                                size: 18,
                                                color: colorScheme.error,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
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

              // Save Button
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
                                ? (widget.recurringHeader != null
                                      ? 'Update Recurring'
                                      : 'Update Expense')
                                : 'Add Expense',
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
