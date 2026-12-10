import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import 'bank_accounts.dart';
import 'image_size.dart';

/// An editable bank account on the invoice layout screen: the four text
/// controllers plus the default flag. [onChanged] fires on every keystroke so
/// the live preview stays current.
class BankAccountDraft {
  final String id;
  final TextEditingController bankName;
  final TextEditingController accountHolderName;
  final TextEditingController accountNumber;
  final TextEditingController ifscCode;
  bool isDefault;
  // Payment QR / UPI of this account.
  final TextEditingController upiId;
  bool showUpi;
  bool showQr;

  /// Stored QR image URL (null when none / removed).
  String? qrUrl;

  /// A newly picked QR image, uploaded when the layout is saved.
  Uint8List? qrBytes;
  int qrSizePercent;
  final VoidCallback onChanged;

  BankAccountDraft({
    String? id,
    String bank = '',
    String holder = '',
    String number = '',
    String ifsc = '',
    this.isDefault = false,
    String upi = '',
    this.showUpi = false,
    this.showQr = false,
    this.qrUrl,
    this.qrSizePercent = kImageSizeDefault,
    required this.onChanged,
  }) : id = id ?? const Uuid().v4(),
       bankName = TextEditingController(text: bank),
       accountHolderName = TextEditingController(text: holder),
       accountNumber = TextEditingController(text: number),
       ifscCode = TextEditingController(text: ifsc),
       upiId = TextEditingController(text: upi) {
    for (final c in _controllers) {
      c.addListener(onChanged);
    }
  }

  factory BankAccountDraft.fromData(
    BankAccountData d, {
    required VoidCallback onChanged,
  }) => BankAccountDraft(
    id: d.id == 'legacy' ? null : d.id,
    bank: d.bankName,
    holder: d.accountHolderName,
    number: d.accountNumber,
    ifsc: d.ifscCode,
    isDefault: d.isDefault,
    upi: d.upiId,
    showUpi: d.showUpi,
    showQr: d.showQr,
    qrUrl: d.qrUrl,
    qrSizePercent: normalizeImageSize(d.qrSizePercent),
    onChanged: onChanged,
  );

  bool get hasQr => qrBytes != null || (qrUrl != null && qrUrl!.isNotEmpty);

  List<TextEditingController> get _controllers => [
    bankName,
    accountHolderName,
    accountNumber,
    ifscCode,
    upiId,
  ];

  BankAccountData toData() => BankAccountData(
    id: id,
    bankName: bankName.text.trim(),
    accountHolderName: accountHolderName.text.trim(),
    accountNumber: accountNumber.text.trim(),
    ifscCode: ifscCode.text.trim(),
    isDefault: isDefault,
    upiId: upiId.text.trim(),
    showUpi: showUpi,
    showQr: showQr,
    qrUrl: qrUrl,
    qrSizePercent: qrSizePercent,
  );

  void dispose() {
    for (final c in _controllers) {
      c.removeListener(onChanged);
      c.dispose();
    }
  }
}
