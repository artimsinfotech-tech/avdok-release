import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/Components/image_crop/pick_and_crop_image.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../services/globals.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../Common/invoice_layout_settings.dart';
import '../Common/bank_account_draft.dart';
import '../Common/bank_accounts.dart';
import '../Common/image_size.dart';
import '../Common/invoice_layout_preview.dart';
import '../Common/invoice_number_format.dart';
import '../../Accounts/Invoice/Common/invoice_reference_details.dart';
import '../Common/modern_color_picker.dart';

class InvoiceLayoutPhone extends StatefulWidget {
  const InvoiceLayoutPhone({super.key});

  @override
  State<InvoiceLayoutPhone> createState() => _InvoiceLayoutPhoneState();
}

class _InvoiceLayoutPhoneState extends State<InvoiceLayoutPhone> {
  // ── Template & Style ──────────────────────────────────────────────────────
  String _selectedTemplate = 'Classic';
  Color _selectedAccentColor = const Color(0xFF1E293B);
  String _selectedFontFamily = 'Inter';

  final List<Map<String, dynamic>> _accentColors = [
    {'name': 'Slate Navy', 'color': const Color(0xFF1E293B)},
    {'name': 'Royal Blue', 'color': const Color(0xFF2563EB)},
    {'name': 'Forest Green', 'color': const Color(0xFF15803D)},
    {'name': 'Crimson Red', 'color': const Color(0xFFB91C1C)},
    {'name': 'Amber Gold', 'color': const Color(0xFFD97706)},
    {'name': 'Charcoal Dark', 'color': const Color(0xFF111827)},
    {'name': 'Teal', 'color': const Color(0xFF0F766E)},
  ];

  final List<String> _fontFamilies = [
    'Inter',
    'Playfair Display',
    'Roboto Mono',
    'Lora',
    'Montserrat',
    'Outfit',
    'Merriweather',
  ];

  final TextEditingController _customColorCtrl = TextEditingController(
    text: '#1E293B',
  );

  // ── Firm Information ──────────────────────────────────────────────────────
  bool _showLogo = true;
  bool _useCustomLogo = false;
  Uint8List? _customLogoBytes;

  bool _useCustomFirmName = false;
  final TextEditingController _customFirmNameCtrl = TextEditingController();
  bool _useCustomAddress = false;
  final TextEditingController _customAddressCtrl = TextEditingController();
  bool _useCustomEmail = false;
  final TextEditingController _customEmailCtrl = TextEditingController();
  bool _useCustomPhone = false;
  final TextEditingController _customPhoneCtrl = TextEditingController();

  // ── GST / PAN ─────────────────────────────────────────────────────────────
  bool _useCustomGst = false;
  final TextEditingController _customGstCtrl = TextEditingController();
  bool _showPanNumber = false;
  // With _askPanOnInvoice on, saving an invoice asks whether to print the PAN.
  bool _askPanOnInvoice = false;
  bool _useCustomPan = false;
  final TextEditingController _customPanCtrl = TextEditingController();

  // ── Terms ─────────────────────────────────────────────────────────────────
  bool _showTerms = true;
  final TextEditingController _termsCtrl = TextEditingController(
    text:
        '1. Payment is due within 15 days of the invoice date.\n'
        '2. Please mention the invoice number in your bank transfer reference.\n'
        '3. Thank you for your business!',
  );

  // ── Bank Details ──────────────────────────────────────────────────────────
  bool _showBankDetails = true;
  // One draft per bank account (the one flagged isDefault is the default).
  // With _selectBankOnInvoice on, the user picks one when saving an invoice.
  late final List<BankAccountDraft> _bankAccounts = [
    BankAccountDraft(
      bank: 'State Bank of India',
      holder: 'Avdok Law Offices',
      number: '39876543210',
      ifsc: 'SBIN0001234',
      isDefault: true,
      upi: 'advoklaw@upi',
      showUpi: true,
      onChanged: _rebuild,
    ),
  ];
  bool _selectBankOnInvoice = false;
  static const List<BankAccountData> _sampleBankAccounts = [
    BankAccountData(
      id: 'sample',
      bankName: 'State Bank of India',
      accountHolderName: 'Avdok Law Offices',
      accountNumber: '39876543210',
      ifscCode: 'SBIN0001234',
      isDefault: true,
      upiId: 'advoklaw@upi',
      showUpi: true,
    ),
  ];

  // Display size of each image, percent of its default size.
  int _logoSize = kImageSizeDefault;
  int _signatureSize = kImageSizeDefault;

  // ── Signature ─────────────────────────────────────────────────────────────
  bool _enableSignature = true;
  bool _showImageSignature = false;
  Uint8List? _signatureBytes;
  final TextEditingController _signatoryTitleCtrl = TextEditingController(
    text: 'Authorized Signatory',
  );

  // ── Misc ──────────────────────────────────────────────────────────────────
  bool _showAdvokAdd = true;
  bool _showQtyColumn = true;
  bool _showDiscountColumn = true;
  bool _showReferenceDetails = true;
  Set<InvoiceReferenceField> _referenceFields = InvoiceReferenceField.values
      .toSet();

  // ── Invoice Number ────────────────────────────────────────────────────────
  final TextEditingController _invoicePrefixCtrl = TextEditingController(
    text: InvoiceNumberFormat.defaultPrefix,
  );
  // Separator / financial-year parts; the prefix lives in _invoicePrefixCtrl.
  InvoiceNumberFormat _invoiceNumberFormat = const InvoiceNumberFormat();

  InvoiceNumberFormat get _currentNumberFormat => _invoiceNumberFormat.copyWith(
    prefix: InvoiceNumberFormat.sanitizePrefix(_invoicePrefixCtrl.text),
  );

  bool _numberFormatDiffers(InvoiceNumberFormat saved) {
    final c = _currentNumberFormat;
    return c.prefix != saved.prefix ||
        c.separator != saved.separator ||
        c.showFy != saved.showFy ||
        c.fySeparator != saved.fySeparator;
  }

  bool _isSaving = false;
  bool _canUpdate = true;
  InvoiceSetting? _existingTemplateRecord;
  String? _loadedLogoUrl;
  String? _loadedSignatureUrl;
  StreamSubscription<List<InvoiceSetting>>? _settingsSub;
  StreamSubscription<Permission>? _permissionSub;

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _initSettingsSubscription();
    _setupPermissionStream();
    for (final ctrl in _allControllers) {
      ctrl.addListener(_rebuild);
    }
    _customColorCtrl.addListener(_onCustomColorChanged);
  }

  List<TextEditingController> get _allControllers => [
    _customFirmNameCtrl,
    _customAddressCtrl,
    _customEmailCtrl,
    _customPhoneCtrl,
    _customGstCtrl,
    _customPanCtrl,
    _termsCtrl,
    _signatoryTitleCtrl,
    _invoicePrefixCtrl,
  ];

  void _setupPermissionStream() {
    final user = Globals.userDetails;
    final isAdmin =
        user?.admin == true ||
        user?.adminAdvocate == true ||
        user?.designationId == null;
    if (isAdmin) return;
    _permissionSub = watchUserPermission('accounts_invoice_layout').listen((
      perm,
    ) {
      if (mounted) setState(() => _canUpdate = perm.hasCanUpdate);
    });
  }

  void _rebuild() => setState(() {});

  // ── Bank accounts ─────────────────────────────────────────────────────────

  BankAccountDraft get _defaultBankDraft => _bankAccounts.firstWhere(
    (a) => a.isDefault,
    orElse: () => _bankAccounts.first,
  );

  List<BankAccountData> get _bankAccountData => [
    for (final a in _bankAccounts) a.toData(),
  ];

  /// Controllers still belong to widgets that are mid-rebuild, so dispose
  /// them after the frame instead of immediately.
  void _disposeLater(List<BankAccountDraft> drafts) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final d in drafts) {
        d.dispose();
      }
    });
  }

  void _addBankAccount() =>
      setState(() => _bankAccounts.add(BankAccountDraft(onChanged: _rebuild)));

  void _removeBankAccount(BankAccountDraft d) {
    if (_bankAccounts.length <= 1) return;
    setState(() {
      _bankAccounts.remove(d);
      if (!_bankAccounts.any((a) => a.isDefault)) {
        _bankAccounts.first.isDefault = true;
      }
      // One account left: nothing to choose between, so it simply prints on
      // every invoice and the "select while creating" option switches off.
      if (_bankAccounts.length <= 1) _selectBankOnInvoice = false;
    });
    _disposeLater([d]);
  }

  void _setDefaultBankAccount(BankAccountDraft d) => setState(() {
    for (final a in _bankAccounts) {
      a.isDefault = identical(a, d);
    }
  });

  /// Replaces all drafts with [data] (one blank default account if empty).
  void _loadBankAccounts(List<BankAccountData> data) {
    final old = List<BankAccountDraft>.of(_bankAccounts);
    _bankAccounts
      ..clear()
      ..addAll([
        for (final d in normalizeDefault(data))
          BankAccountDraft.fromData(d, onChanged: _rebuild),
      ]);
    if (_bankAccounts.isEmpty) {
      _bankAccounts.add(BankAccountDraft(isDefault: true, onChanged: _rebuild));
    }
    _disposeLater(old);
  }

  void _populateDefaultFirmValues() {
    final firm = Globals.firmDetails;
    _customFirmNameCtrl.text = firm?.firmName ?? 'Avdok Law Offices';
    _customEmailCtrl.text =
        Globals.userDetails?.email ?? 'contact@advoklaw.com';
    _customPhoneCtrl.text =
        Globals.userDetails?.phoneNumber ?? '+91 98765 43210';
    if (firm == null) {
      _customAddressCtrl.text = '404 Court Complex, New Delhi, Delhi 110001';
    } else {
      final parts = [
        if (firm.landmark?.trim().isNotEmpty == true) firm.landmark!.trim(),
        if (firm.city?.trim().isNotEmpty == true) firm.city!.trim(),
        if (firm.state?.trim().isNotEmpty == true) firm.state!.trim(),
        if (firm.pincode?.trim().isNotEmpty == true) firm.pincode!.trim(),
      ];
      _customAddressCtrl.text = parts.isEmpty
          ? '404 Court Complex, New Delhi, Delhi 110001'
          : parts.join(', ');
    }
  }

  void _onCustomColorChanged() {
    String text = _customColorCtrl.text.trim();
    if (text.isEmpty) return;
    if (!text.startsWith('#')) text = '#$text';
    if (text.length == 7 || text.length == 9) {
      try {
        final hex = text.replaceFirst('#', '');
        int val = int.parse(hex, radix: 16);
        if (hex.length == 6) val = 0xFF000000 | val;
        final newColor = Color(val);
        if (newColor != _selectedAccentColor) {
          setState(() => _selectedAccentColor = newColor);
        }
      } catch (_) {}
    }
  }

  void _selectAccentColor(Color color) {
    setState(() {
      _selectedAccentColor = color;
      final hex =
          '#${color.toARGB32().toRadixString(16).substring(2).toUpperCase()}';
      _customColorCtrl.value = TextEditingValue(
        text: hex,
        selection: TextSelection.collapsed(offset: hex.length),
      );
    });
  }

  void _showColorPickerDialog() async {
    final color = await showModernColorPicker(
      context: context,
      initialColor: _selectedAccentColor,
    );
    if (color != null) _selectAccentColor(color);
  }

  Future<void> _pickCustomLogoImage() async {
    final cropped = await pickAndCropImage(
      context,
      preset: ImageCropPreset.invoiceLogo,
    );
    if (cropped == null || !mounted) return;
    setState(() {
      _customLogoBytes = cropped.bytes;
      _useCustomLogo = true;
    });
  }

  Future<void> _pickSignatureImage() async {
    final cropped = await pickAndCropImage(
      context,
      preset: ImageCropPreset.signature,
    );
    if (cropped == null || !mounted) return;
    setState(() {
      _signatureBytes = cropped.bytes;
      _showImageSignature = true;
    });
  }

  /// The bank accounts stored on [record]; entries saved before QR / UPI
  /// moved into the accounts get the firm-wide values on the default account.
  List<BankAccountData> _recordBankAccounts(InvoiceSetting record) =>
      parseBankAccounts(
        record.bankAccounts,
        legacyBankName: record.bankName,
        legacyAccountHolderName: record.accountHolderName,
        legacyAccountNumber: record.accountNumber,
        legacyIfscCode: record.ifscCode,
        legacyPayment: PaymentFallback(
          upiId: record.upiId ?? '',
          showUpi: record.showPaymentUpi ?? false,
          showQr: record.showPaymentQr ?? false,
          qrUrl: record.paymentQrUrl,
          qrSizePercent: normalizeImageSize(record.paymentQrSizePercent),
        ),
      );

  /// Picks the payment QR image of one bank account (uploaded on save).
  Future<void> _pickAccountQr(BankAccountDraft account) async {
    final cropped = await pickAndCropImage(
      context,
      preset: ImageCropPreset.paymentQr,
    );
    if (cropped == null || !mounted) return;
    setState(() {
      account.qrBytes = cropped.bytes;
      account.showQr = true;
    });
  }

  void _resetToDefaults() {
    setState(() {
      _selectedTemplate = 'Classic';
      _selectedAccentColor = const Color(0xFF1E293B);
      _selectedFontFamily = 'Inter';
      _showLogo = true;
      _useCustomLogo = false;
      _customLogoBytes = null;
      _showBankDetails = true;
      _logoSize = kImageSizeDefault;
      _signatureSize = kImageSizeDefault;
      _enableSignature = true;
      _showImageSignature = false;
      _signatureBytes = null;
      _showTerms = true;
      _useCustomFirmName = false;
      _useCustomAddress = false;
      _useCustomEmail = false;
      _useCustomPhone = false;
      _showAdvokAdd = true;
      _showQtyColumn = true;
      _showDiscountColumn = true;
      _showReferenceDetails = true;
      _referenceFields = InvoiceReferenceField.values.toSet();
      _invoicePrefixCtrl.text = InvoiceNumberFormat.defaultPrefix;
      _invoiceNumberFormat = const InvoiceNumberFormat();
      _useCustomGst = false;
      _customGstCtrl.clear();
      _showPanNumber = false;
      _askPanOnInvoice = false;
      _useCustomPan = false;
      _customPanCtrl.clear();
      _customColorCtrl.text = '#1E293B';
      _signatoryTitleCtrl.text = 'Authorized Signatory';
      _termsCtrl.text =
          '1. Payment is due within 15 days of the invoice date.\n'
          '2. Please mention the invoice number in your bank transfer reference.\n'
          '3. Thank you for your business!';
      _loadBankAccounts(_sampleBankAccounts);
      _selectBankOnInvoice = false;
      _populateDefaultFirmValues();
    });
    ToastService.show('Settings reset to defaults');
  }

  void _initSettingsSubscription() {
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (firmId == null) return;
    final db = AppDatabase.instance;
    final query = db.select(db.invoiceSettings)
      ..where(
        (t) => Expression.and([
          t.firmId.equals(firmId),
          t.rowDeleted.equals(false),
        ]),
      )
      ..limit(1);
    _settingsSub = query.watch().listen((records) {
      if (!mounted) return;
      if (records.isNotEmpty) {
        final record = records.first;
        setState(() {
          _existingTemplateRecord = record;
          _selectedTemplate = record.templateType ?? 'Classic';
          if (record.color != null) {
            try {
              String hex = record.color!.trim();
              if (!hex.startsWith('#')) hex = '#$hex';
              _customColorCtrl.text = hex;
              final hexVal = hex.replaceFirst('#', '');
              int val = int.parse(hexVal, radix: 16);
              if (hexVal.length == 6) val = 0xFF000000 | val;
              _selectedAccentColor = Color(val);
            } catch (_) {}
          }
          _selectedFontFamily = record.font ?? 'Inter';
          _showLogo = record.showFirmLogo ?? true;
          _useCustomLogo = record.logoSource == 'Custom';
          _loadedLogoUrl = record.customLogoUrl;
          _useCustomFirmName = record.firmNameSource == 'Custom';
          if (record.customFirmName != null) {
            _customFirmNameCtrl.text = record.customFirmName!;
          }
          _useCustomAddress = record.firmAddressSource == 'Custom';
          if (record.customFirmAddress != null) {
            _customAddressCtrl.text = record.customFirmAddress!;
          }
          _useCustomEmail = record.firmEmailSource == 'Custom';
          if (record.customFirmEmail != null) {
            _customEmailCtrl.text = record.customFirmEmail!;
          }
          _useCustomPhone = record.firmPhoneNumberSource == 'Custom';
          if (record.customFirmPhoneNumber != null) {
            _customPhoneCtrl.text = record.customFirmPhoneNumber!;
          }
          _showTerms = record.showTermsAndCondition ?? true;
          if (record.termsAndConditionData != null) {
            _termsCtrl.text = record.termsAndConditionData!;
          }
          _showBankDetails = record.showBankDetails ?? true;
          _loadBankAccounts(_recordBankAccounts(record));
          _selectBankOnInvoice = record.selectBankOnInvoice ?? false;
          _logoSize = normalizeImageSize(record.logoSizePercent);
          _signatureSize = normalizeImageSize(record.signatureSizePercent);
          _enableSignature = record.showSignatureArea ?? true;
          _signatoryTitleCtrl.text =
              record.signatoryTitel ?? 'Authorized Signatory';
          _showImageSignature = record.showImageSignature ?? false;
          _loadedSignatureUrl = record.signatureUrl;
          _showAdvokAdd = record.showAdvokAdd ?? true;
          _showQtyColumn = record.showQtyColumn ?? true;
          _showDiscountColumn = record.showDiscountColumn ?? true;
          _showReferenceDetails = record.showReferenceDetails ?? true;
          _referenceFields = ReferenceFieldSelection.parse(
            record.referenceDetailFields,
          );
          final numberFormat = InvoiceNumberFormat.fromSettings(record);
          _invoicePrefixCtrl.text = numberFormat.prefix;
          _invoiceNumberFormat = numberFormat;
          _useCustomGst = record.gstNumberSource == 'Custom';
          if (record.gstNumber != null) {
            _customGstCtrl.text = record.gstNumber!;
          }
          _showPanNumber = record.showPanNumber ?? false;
          _askPanOnInvoice = record.askPanOnInvoice ?? false;
          _useCustomPan = record.panNoSource == 'Custom';
          if (record.panNumber != null) _customPanCtrl.text = record.panNumber!;
        });
      } else {
        setState(() => _populateDefaultFirmValues());
      }
    });
  }

  bool _hasUnsavedChanges() {
    final record = _existingTemplateRecord;
    if (record != null) {
      Color recordColor = const Color(0xFF1E293B);
      if (record.color != null) {
        try {
          String hex = record.color!.trim();
          if (!hex.startsWith('#')) hex = '#$hex';
          final hexVal = hex.replaceFirst('#', '');
          int val = int.parse(hexVal, radix: 16);
          if (hexVal.length == 6) val = 0xFF000000 | val;
          recordColor = Color(val);
        } catch (_) {}
      }
      return _selectedTemplate != (record.templateType ?? 'Classic') ||
          _selectedAccentColor.toARGB32() != recordColor.toARGB32() ||
          _selectedFontFamily != (record.font ?? 'Inter') ||
          _showLogo != (record.showFirmLogo ?? true) ||
          _useCustomLogo != (record.logoSource == 'Custom') ||
          _customLogoBytes != null ||
          (_loadedLogoUrl ?? '') != (record.customLogoUrl ?? '') ||
          _useCustomFirmName != (record.firmNameSource == 'Custom') ||
          _customFirmNameCtrl.text.trim() != (record.customFirmName ?? '') ||
          _useCustomAddress != (record.firmAddressSource == 'Custom') ||
          _customAddressCtrl.text.trim() != (record.customFirmAddress ?? '') ||
          _useCustomEmail != (record.firmEmailSource == 'Custom') ||
          _customEmailCtrl.text.trim() != (record.customFirmEmail ?? '') ||
          _useCustomPhone != (record.firmPhoneNumberSource == 'Custom') ||
          _customPhoneCtrl.text.trim() !=
              (record.customFirmPhoneNumber ?? '') ||
          _showTerms != (record.showTermsAndCondition ?? true) ||
          _termsCtrl.text.trim() != (record.termsAndConditionData ?? '') ||
          _showBankDetails != (record.showBankDetails ?? true) ||
          bankAccountsSignature(_bankAccountData) !=
              bankAccountsSignature(_recordBankAccounts(record)) ||
          _selectBankOnInvoice != (record.selectBankOnInvoice ?? false) ||
          _logoSize != normalizeImageSize(record.logoSizePercent) ||
          _signatureSize != normalizeImageSize(record.signatureSizePercent) ||
          _bankAccounts.any((a) => a.qrBytes != null) ||
          _enableSignature != (record.showSignatureArea ?? true) ||
          _signatoryTitleCtrl.text.trim() !=
              (record.signatoryTitel ?? 'Authorized Signatory') ||
          _showImageSignature != (record.showImageSignature ?? false) ||
          _signatureBytes != null ||
          (_loadedSignatureUrl ?? '') != (record.signatureUrl ?? '') ||
          _showAdvokAdd != (record.showAdvokAdd ?? true) ||
          _showQtyColumn != (record.showQtyColumn ?? true) ||
          _showDiscountColumn != (record.showDiscountColumn ?? true) ||
          _showReferenceDetails != (record.showReferenceDetails ?? true) ||
          ReferenceFieldSelection.encode(_referenceFields) !=
              ReferenceFieldSelection.encode(
                ReferenceFieldSelection.parse(record.referenceDetailFields),
              ) ||
          _numberFormatDiffers(InvoiceNumberFormat.fromSettings(record)) ||
          _useCustomGst != (record.gstNumberSource == 'Custom') ||
          _customGstCtrl.text.trim() != (record.gstNumber ?? '') ||
          _showPanNumber != (record.showPanNumber ?? false) ||
          _askPanOnInvoice != (record.askPanOnInvoice ?? false) ||
          _useCustomPan != (record.panNoSource == 'Custom') ||
          _customPanCtrl.text.trim() != (record.panNumber ?? '');
    }
    return _selectedTemplate != 'Classic' ||
        _selectedAccentColor.toARGB32() != const Color(0xFF1E293B).toARGB32() ||
        _selectedFontFamily != 'Inter' ||
        _showLogo != true ||
        _useCustomLogo ||
        _customLogoBytes != null ||
        _useCustomFirmName ||
        _useCustomAddress ||
        _useCustomEmail ||
        _useCustomPhone ||
        _showTerms != true ||
        _showBankDetails != true ||
        _bankAccounts.any((a) => a.qrBytes != null) ||
        _enableSignature != true ||
        _showImageSignature ||
        _signatureBytes != null ||
        _showAdvokAdd != true ||
        _showQtyColumn != true ||
        _showDiscountColumn != true ||
        _showReferenceDetails != true ||
        ReferenceFieldSelection.encode(_referenceFields) != null ||
        _numberFormatDiffers(const InvoiceNumberFormat()) ||
        _useCustomGst ||
        _showPanNumber ||
        _askPanOnInvoice ||
        _useCustomPan;
  }

  Future<void> _saveSettings() async {
    if (!Globals.checkInternetWithToast()) return;
    final firmId = Globals.firmDetails?.id ?? Globals.userDetails?.firmId;
    if (firmId == null) {
      ToastService.show('No firm ID found', type: ToastType.error);
      return;
    }

    if (_currentNumberFormat.prefix.isEmpty) {
      ToastService.show(
        'Invoice number prefix is required',
        type: ToastType.error,
      );
      return;
    }

    if (_useCustomLogo && _customLogoBytes == null && _loadedLogoUrl == null) {
      ToastService.show(
        'Please upload a custom logo image',
        type: ToastType.error,
      );
      return;
    }
    if (_useCustomFirmName && _customFirmNameCtrl.text.trim().isEmpty) {
      ToastService.show('Custom firm name is required', type: ToastType.error);
      return;
    }
    if (_useCustomAddress && _customAddressCtrl.text.trim().isEmpty) {
      ToastService.show(
        'Custom firm address is required',
        type: ToastType.error,
      );
      return;
    }
    if (_useCustomEmail && _customEmailCtrl.text.trim().isEmpty) {
      ToastService.show('Custom firm email is required', type: ToastType.error);
      return;
    }
    if (_useCustomPhone) {
      final phone = _customPhoneCtrl.text.trim();
      if (phone.isEmpty) {
        ToastService.show(
          'Custom firm phone number is required',
          type: ToastType.error,
        );
        return;
      }
      if (phone.length != 10) {
        ToastService.show(
          'Custom firm phone number must be exactly 10 digits',
          type: ToastType.error,
        );
        return;
      }
    }
    if (_showImageSignature &&
        _signatureBytes == null &&
        _loadedSignatureUrl == null) {
      ToastService.show(
        'Please upload a signature image',
        type: ToastType.error,
      );
      return;
    }
    for (var i = 0; i < _bankAccounts.length; i++) {
      final a = _bankAccounts[i];
      final prefix = _bankAccounts.length > 1 ? 'Bank account ${i + 1}: ' : '';
      if (a.showUpi && a.upiId.text.trim().isEmpty) {
        ToastService.show('${prefix}UPI ID is required', type: ToastType.error);
        return;
      }
      if (a.showQr && !a.hasQr) {
        ToastService.show(
          '${prefix}Please upload a payment QR image',
          type: ToastType.error,
        );
        return;
      }
    }
    if (_showBankDetails) {
      for (var i = 0; i < _bankAccounts.length; i++) {
        final a = _bankAccounts[i];
        final prefix = _bankAccounts.length > 1
            ? 'Bank account ${i + 1}: '
            : '';
        String? missing;
        if (a.bankName.text.trim().isEmpty) {
          missing = 'Bank name';
        } else if (a.accountHolderName.text.trim().isEmpty) {
          missing = 'Account holder name';
        } else if (a.accountNumber.text.trim().isEmpty) {
          missing = 'Account number';
        } else if (a.ifscCode.text.trim().isEmpty) {
          missing = 'IFSC code';
        }
        if (missing != null) {
          ToastService.show(
            '$prefix$missing is required',
            type: ToastType.error,
          );
          return;
        }
      }
    }

    setState(() => _isSaving = true);
    try {
      final db = AppDatabase.instance;
      final existingLocal =
          await (db.select(db.invoiceSettings)
                ..where(
                  (t) => Expression.and([
                    t.firmId.equals(firmId),
                    t.rowDeleted.equals(false),
                  ]),
                )
                ..limit(1))
              .getSingleOrNull();

      final uuidStr =
          existingLocal?.id ?? _existingTemplateRecord?.id ?? const Uuid().v4();
      final isInsert = existingLocal == null && _existingTemplateRecord == null;
      final hexColor =
          '#${_selectedAccentColor.toARGB32().toRadixString(16).substring(2).toUpperCase()}';

      // Upload newly picked per-account QR images. Their URLs live inside

      // bank_accounts (and in the copies frozen on invoices), so a replaced QR

      // is never deleted here; the storage orphan cleanup removes it once

      // nothing references it any more.

      for (final a in _bankAccounts) {
        final bytes = a.qrBytes;

        if (bytes == null) continue;

        final urls = await LocalToCloud.uploadFiles([
          FileUploadInfo(
            fieldName: 'qr',

            storagePath:
                'invoice_settings/$uuidStr/payment_qr_${a.id}_${DateTime.now().millisecondsSinceEpoch}.png',

            file: bytes,

            fileExtension: 'png',
          ),
        ]);

        a.qrUrl = urls['qr'];

        a.qrBytes = null;
      }

      final Map<String, dynamic> data = {
        'id': uuidStr,
        'firm_id': firmId,
        'template_type': _selectedTemplate,
        'color': hexColor,
        'font': _selectedFontFamily,
        'show_firm_logo': _showLogo,
        'logo_source': _useCustomLogo ? 'Custom' : 'Default',
        'firm_name_source': _useCustomFirmName ? 'Custom' : 'Default',
        'custom_firm_name': _customFirmNameCtrl.text.trim(),
        'firm_address_source': _useCustomAddress ? 'Custom' : 'Default',
        'custom_firm_address': _customAddressCtrl.text.trim(),
        'firm_email_source': _useCustomEmail ? 'Custom' : 'Default',
        'custom_firm_email': _customEmailCtrl.text.trim(),
        'firm_phone_number_source': _useCustomPhone ? 'Custom' : 'Default',
        'custom_firm_phone_number': _customPhoneCtrl.text.trim(),
        'show_terms_and_condition': _showTerms,
        'terms_and_condition_data': _termsCtrl.text.trim(),
        'show_bank_details': _showBankDetails,
        // The single bank columns mirror the default account.
        'bank_name': _defaultBankDraft.bankName.text.trim(),
        'account_holder_name': _defaultBankDraft.accountHolderName.text.trim(),
        'account_number': _defaultBankDraft.accountNumber.text.trim(),
        'ifsc_code': _defaultBankDraft.ifscCode.text.trim(),
        'bank_accounts': encodeBankAccounts(_bankAccountData),
        'select_bank_on_invoice':
            _selectBankOnInvoice && _bankAccounts.length > 1,
        // Firm-wide QR / UPI columns mirror the default account.
        'upi_id': _defaultBankDraft.upiId.text.trim(),
        'show_payment_upi': _defaultBankDraft.showUpi,
        'show_payment_qr': _defaultBankDraft.showQr,
        'payment_qr_url': _defaultBankDraft.qrUrl,
        'logo_size_percent': _logoSize,
        'signature_size_percent': _signatureSize,
        'payment_qr_size_percent': _defaultBankDraft.qrSizePercent,
        'show_signature_area': _enableSignature,
        'signatory_titel': _signatoryTitleCtrl.text.trim(),
        'show_image_signature': _showImageSignature,
        'show_advok_add': _showAdvokAdd,
        'show_qty_column': _showQtyColumn,
        'show_discount_column': _showDiscountColumn,
        'show_reference_details': _showReferenceDetails,
        'reference_detail_fields': ReferenceFieldSelection.encode(
          _referenceFields,
        ),
        'invoice_number_prefix': _currentNumberFormat.prefix,
        'invoice_number_separator': _currentNumberFormat.separator,
        'invoice_number_show_fy': _currentNumberFormat.showFy,
        'invoice_number_fy_format': _currentNumberFormat.fyFormat,
        'gst_number_source': _useCustomGst ? 'Custom' : 'Default',
        'gst_number': _useCustomGst ? _customGstCtrl.text.trim() : null,
        'show_pan_number': _showPanNumber,
        'ask_pan_on_invoice': _showPanNumber && _askPanOnInvoice,
        'pan_no_source': _useCustomPan ? 'Custom' : 'Default',
        'pan_number': _useCustomPan ? _customPanCtrl.text.trim() : null,
      };

      if (_customLogoBytes == null) data['custom_logo_url'] = _loadedLogoUrl;
      if (_signatureBytes == null) data['signature_url'] = _loadedSignatureUrl;

      final List<FileUploadInfo> uploadFiles = [];
      if (_customLogoBytes != null) {
        uploadFiles.add(
          FileUploadInfo(
            fieldName: 'custom_logo_url',
            storagePath:
                'invoice_settings/$uuidStr/custom_logo_${DateTime.now().millisecondsSinceEpoch}.png',
            file: _customLogoBytes!,
            fileExtension: 'png',
          ),
        );
      }
      if (_signatureBytes != null) {
        uploadFiles.add(
          FileUploadInfo(
            fieldName: 'signature_url',
            storagePath:
                'invoice_settings/$uuidStr/signature_${DateTime.now().millisecondsSinceEpoch}.png',
            file: _signatureBytes!,
            fileExtension: 'png',
          ),
        );
      }

      final List<String> clearFiles = [];
      if (_existingTemplateRecord?.customLogoUrl != null &&
          _loadedLogoUrl == null &&
          _customLogoBytes == null) {
        clearFiles.add('custom_logo_url');
      }
      if (_existingTemplateRecord?.signatureUrl != null &&
          _loadedSignatureUrl == null &&
          _signatureBytes == null) {
        clearFiles.add('signature_url');
      }

      if (!mounted) return;
      await LocalToCloud.syncData(
        context: context,
        popOnSuccess: false,
        ops: [
          SyncOp(
            tableName: 'invoice_settings',
            type: isInsert ? SyncType.insert : SyncType.update,
            data: data,
            files: uploadFiles.isNotEmpty ? uploadFiles : null,
            deleteOldFile: true,
            clearFiles: clearFiles.isNotEmpty ? clearFiles : null,
            description: isInsert
                ? 'Created invoice layout settings'
                : 'Updated invoice layout settings',
          ),
        ],
      );

      final record = await (db.select(
        db.invoiceSettings,
      )..where((t) => t.id.equals(uuidStr))).getSingleOrNull();
      if (record != null) {
        setState(() {
          _existingTemplateRecord = record;
          _loadedLogoUrl = record.customLogoUrl;
          _loadedSignatureUrl = record.signatureUrl;
          _customLogoBytes = null;
          _signatureBytes = null;
        });
      }
      ToastService.show('Invoice layout settings saved successfully');
    } catch (e) {
      debugPrint('Error saving invoice layout settings: $e');
      ToastService.show('Failed to save settings: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  void dispose() {
    _settingsSub?.cancel();
    _permissionSub?.cancel();
    _customColorCtrl.removeListener(_onCustomColorChanged);
    for (final ctrl in _allControllers) {
      ctrl.removeListener(_rebuild);
    }
    for (final a in _bankAccounts) {
      a.dispose();
    }
    _customColorCtrl.dispose();
    for (final ctrl in _allControllers) {
      ctrl.dispose();
    }
    super.dispose();
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PhoneScaffold(
      backgroundColor: colorScheme.surface,
      appBar: AppBar(
        leading: AppBackButton(
          onPressed: () async {
            if (_hasUnsavedChanges()) {
              final confirmed = await ConfirmationDialog.show(
                context: context,
                title: 'Exit Invoice Settings',
                message:
                    'Are you sure you want to exit? Unsaved settings will be lost.',
                confirmText: 'Exit',
                isDestructive: true,
                icon: Icons.exit_to_app_rounded,
                onConfirm: () {},
              );
              if (confirmed == true && context.mounted) Navigator.pop(context);
            } else {
              Navigator.pop(context);
            }
          },
        ),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Invoice Settings',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              behavior: HitTestBehavior.opaque,
              child: ListView(
                padding: const EdgeInsets.only(top: 10, bottom: 24),
                children: [
                  // ── Live Preview ──────────────────────────────────────────────
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.remove_red_eye_outlined,
                              color: colorScheme.primary,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Live Preview',
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: colorScheme.onSurface,
                              ),
                            ),
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.primary.withValues(
                                  alpha: 0.1,
                                ),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                'A4 Layout',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          height: 420,
                          decoration: BoxDecoration(
                            color: theme.brightness == Brightness.dark
                                ? const Color(0xFF1E1E1E)
                                : const Color(0xFFECEFF1),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: colorScheme.outline.withValues(alpha: 0.5),
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final scale =
                                    (constraints.maxWidth - 32) /
                                    InvoiceLayoutPreview.pageWidth;
                                return SingleChildScrollView(
                                  padding: const EdgeInsets.all(16),
                                  child: Center(
                                    child: InvoiceLayoutPreview(
                                      scale: scale,
                                      selectedTemplate: _selectedTemplate,
                                      selectedAccentColor: _selectedAccentColor,
                                      selectedFontFamily: _selectedFontFamily,
                                      showLogo: _showLogo,
                                      useCustomLogo: _useCustomLogo,
                                      customLogoBytes: _customLogoBytes,
                                      customLogoUrl: _loadedLogoUrl,
                                      useCustomFirmName: _useCustomFirmName,
                                      customFirmName: _customFirmNameCtrl.text,
                                      useCustomAddress: _useCustomAddress,
                                      customAddress: _customAddressCtrl.text,
                                      useCustomEmail: _useCustomEmail,
                                      customEmail: _customEmailCtrl.text,
                                      useCustomPhone: _useCustomPhone,
                                      customPhone: _customPhoneCtrl.text,
                                      showTerms: _showTerms,
                                      termsText: _termsCtrl.text,
                                      showBankDetails: _showBankDetails,
                                      bankName: _defaultBankDraft.bankName.text,
                                      accountName: _defaultBankDraft
                                          .accountHolderName
                                          .text,
                                      accountNumber:
                                          _defaultBankDraft.accountNumber.text,
                                      ifscCode: _defaultBankDraft.ifscCode.text,
                                      upiId: _defaultBankDraft.upiId.text,
                                      showPaymentUpi: _defaultBankDraft.showUpi,
                                      showPaymentQr: _defaultBankDraft.showQr,
                                      paymentQrBytes: _defaultBankDraft.qrBytes,
                                      paymentQrUrl: _defaultBankDraft.qrUrl,
                                      logoSizePercent: _logoSize,
                                      signatureSizePercent: _signatureSize,
                                      paymentQrSizePercent:
                                          _defaultBankDraft.qrSizePercent,
                                      enableSignature: _enableSignature,
                                      showImageSignature: _showImageSignature,
                                      signatureBytes: _signatureBytes,
                                      signatureUrl: _loadedSignatureUrl,
                                      signatoryTitle: _signatoryTitleCtrl.text,
                                      showAdvokAdd: _showAdvokAdd,
                                      showQtyColumn: _showQtyColumn,
                                      showDiscountColumn: _showDiscountColumn,
                                      showReferenceDetails:
                                          _showReferenceDetails,
                                      referenceFields: _referenceFields,
                                      invoiceNumber:
                                          (_currentNumberFormat.prefix.isEmpty
                                                  ? _currentNumberFormat.copyWith(
                                                      prefix:
                                                          InvoiceNumberFormat
                                                              .defaultPrefix,
                                                    )
                                                  : _currentNumberFormat)
                                              .format(DateTime.now(), 89),
                                      useCustomGst: _useCustomGst,
                                      customGst: _customGstCtrl.text,
                                      showPanNumber: _showPanNumber,
                                      useCustomPan: _useCustomPan,
                                      customPan: _customPanCtrl.text,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // ── Settings ──────────────────────────────────────────────────
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: InvoiceLayoutSettings(
                      selectedTemplate: _selectedTemplate,
                      onTemplateChanged: (t) =>
                          setState(() => _selectedTemplate = t),
                      selectedAccentColor: _selectedAccentColor,
                      accentColors: _accentColors,
                      customColorCtrl: _customColorCtrl,
                      onShowColorPicker: _showColorPickerDialog,
                      onAccentColorSelected: _selectAccentColor,
                      selectedFontFamily: _selectedFontFamily,
                      fontFamilies: _fontFamilies,
                      onFontFamilyChanged: (f) =>
                          setState(() => _selectedFontFamily = f),
                      invoicePrefixCtrl: _invoicePrefixCtrl,
                      invoiceNumberFormat: _invoiceNumberFormat,
                      onInvoiceNumberFormatChanged: (f) =>
                          setState(() => _invoiceNumberFormat = f),
                      showLogo: _showLogo,
                      onShowLogoChanged: (v) => setState(() => _showLogo = v),
                      useCustomLogo: _useCustomLogo,
                      onUseCustomLogoChanged: (v) => setState(() {
                        _useCustomLogo = v;
                        if (!v) {
                          _customLogoBytes = null;
                          _loadedLogoUrl = null;
                        }
                      }),
                      customLogoBytes: _customLogoBytes,
                      loadedLogoUrl: _loadedLogoUrl,
                      onPickCustomLogo: _pickCustomLogoImage,
                      logoSizePercent: _logoSize,
                      onLogoSizeChanged: (v) => setState(() => _logoSize = v),
                      onRemoveCustomLogo: () => setState(() {
                        _customLogoBytes = null;
                        _loadedLogoUrl = null;
                      }),
                      useCustomFirmName: _useCustomFirmName,
                      onUseCustomFirmNameChanged: (v) => setState(() {
                        _useCustomFirmName = v;
                        if (!v) _customFirmNameCtrl.clear();
                      }),
                      customFirmNameCtrl: _customFirmNameCtrl,
                      useCustomAddress: _useCustomAddress,
                      onUseCustomAddressChanged: (v) => setState(() {
                        _useCustomAddress = v;
                        if (!v) _customAddressCtrl.clear();
                      }),
                      customAddressCtrl: _customAddressCtrl,
                      useCustomEmail: _useCustomEmail,
                      onUseCustomEmailChanged: (v) => setState(() {
                        _useCustomEmail = v;
                        if (!v) _customEmailCtrl.clear();
                      }),
                      customEmailCtrl: _customEmailCtrl,
                      useCustomPhone: _useCustomPhone,
                      onUseCustomPhoneChanged: (v) => setState(() {
                        _useCustomPhone = v;
                        if (!v) _customPhoneCtrl.clear();
                      }),
                      customPhoneCtrl: _customPhoneCtrl,
                      showTerms: _showTerms,
                      onShowTermsChanged: (v) => setState(() => _showTerms = v),
                      termsCtrl: _termsCtrl,
                      showBankDetails: _showBankDetails,
                      onShowBankDetailsChanged: (v) =>
                          setState(() => _showBankDetails = v),
                      bankAccounts: _bankAccounts,
                      onAddBankAccount: _addBankAccount,
                      onRemoveBankAccount: _removeBankAccount,
                      onSetDefaultBankAccount: _setDefaultBankAccount,
                      selectBankOnInvoice: _selectBankOnInvoice,
                      onSelectBankOnInvoiceChanged: (v) =>
                          setState(() => _selectBankOnInvoice = v),
                      onPickAccountQr: _pickAccountQr,
                      onBankAccountsChanged: (change) => setState(change),
                      enableSignature: _enableSignature,
                      onEnableSignatureChanged: (v) =>
                          setState(() => _enableSignature = v),
                      showImageSignature: _showImageSignature,
                      onShowImageSignatureChanged: (v) => setState(() {
                        _showImageSignature = v;
                        if (!v) {
                          _signatureBytes = null;
                          _loadedSignatureUrl = null;
                        }
                      }),
                      signatureBytes: _signatureBytes,
                      loadedSignatureUrl: _loadedSignatureUrl,
                      onPickSignature: _pickSignatureImage,
                      signatureSizePercent: _signatureSize,
                      onSignatureSizeChanged: (v) =>
                          setState(() => _signatureSize = v),
                      onRemoveSignature: () => setState(() {
                        _signatureBytes = null;
                        _loadedSignatureUrl = null;
                      }),
                      signatoryTitleCtrl: _signatoryTitleCtrl,
                      showAdvokAdd: _showAdvokAdd,
                      onShowAdvokAddChanged: (v) =>
                          setState(() => _showAdvokAdd = v),
                      showReferenceDetails: _showReferenceDetails,
                      onShowReferenceDetailsChanged: (v) =>
                          setState(() => _showReferenceDetails = v),
                      referenceFields: _referenceFields,
                      onReferenceFieldsChanged: (v) =>
                          setState(() => _referenceFields = v),
                      showQtyColumn: _showQtyColumn,
                      onShowQtyColumnChanged: (v) =>
                          setState(() => _showQtyColumn = v),
                      showDiscountColumn: _showDiscountColumn,
                      onShowDiscountColumnChanged: (v) =>
                          setState(() => _showDiscountColumn = v),
                      useCustomGst: _useCustomGst,
                      onUseCustomGstChanged: (v) =>
                          setState(() => _useCustomGst = v),
                      customGstCtrl: _customGstCtrl,
                      showPanNumber: _showPanNumber,
                      onShowPanNumberChanged: (v) =>
                          setState(() => _showPanNumber = v),
                      askPanOnInvoice: _askPanOnInvoice,
                      onAskPanOnInvoiceChanged: (v) =>
                          setState(() => _askPanOnInvoice = v),
                      useCustomPan: _useCustomPan,
                      onUseCustomPanChanged: (v) =>
                          setState(() => _useCustomPan = v),
                      customPanCtrl: _customPanCtrl,
                      readOnly: !_canUpdate,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // ── Fixed Footer ──────────────────────────────────────────────
          Container(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 12,
              bottom: MediaQuery.of(context).padding.bottom + 12,
            ),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              border: Border(
                top: BorderSide(
                  color: colorScheme.outline.withValues(alpha: 0.5),
                ),
              ),
            ),
            child: Row(
              children: [
                if (_canUpdate) ...[
                  OutlinedButton.icon(
                    onPressed: _resetToDefaults,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      side: BorderSide(color: colorScheme.outline),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Reset'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: (_isSaving || !_hasUnsavedChanges())
                          ? null
                          : _saveSettings,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: colorScheme.primary,
                        foregroundColor: colorScheme.onPrimary,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: _isSaving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.save_rounded, size: 18),
                      label: Text(
                        _isSaving ? 'Saving...' : 'Save Settings',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
