import 'dart:convert';

/// The firm-wide payment QR / UPI settings (the legacy invoice_settings
/// columns). Used to fill in accounts / invoice copies saved before QR and UPI
/// moved into each bank account.
class PaymentFallback {
  final String upiId;
  final bool showUpi;
  final bool showQr;
  final String? qrUrl;
  final int qrSizePercent;

  const PaymentFallback({
    this.upiId = '',
    this.showUpi = false,
    this.showQr = false,
    this.qrUrl,
    this.qrSizePercent = 100,
  });
}

/// One bank account of the firm, as stored (JSON) in
/// `invoice_settings.bank_accounts`, including its own payment QR / UPI.
/// Pure Dart so the PDF generator can use it.
class BankAccountData {
  final String id;
  final String bankName;
  final String accountHolderName;
  final String accountNumber;
  final String ifscCode;
  final bool isDefault;
  // Payment QR / UPI of this account (shown in the "Scan to pay" box).
  final String upiId;
  final bool showUpi;
  final bool showQr;
  final String? qrUrl;
  final int qrSizePercent;

  const BankAccountData({
    required this.id,
    this.bankName = '',
    this.accountHolderName = '',
    this.accountNumber = '',
    this.ifscCode = '',
    this.isDefault = false,
    this.upiId = '',
    this.showUpi = false,
    this.showQr = false,
    this.qrUrl,
    this.qrSizePercent = 100,
  });

  bool get hasQrImage => qrUrl != null && qrUrl!.trim().isNotEmpty;

  bool get isComplete =>
      bankName.trim().isNotEmpty &&
      accountHolderName.trim().isNotEmpty &&
      accountNumber.trim().isNotEmpty &&
      ifscCode.trim().isNotEmpty;

  BankAccountData copyWith({bool? isDefault}) => BankAccountData(
    id: id,
    bankName: bankName,
    accountHolderName: accountHolderName,
    accountNumber: accountNumber,
    ifscCode: ifscCode,
    isDefault: isDefault ?? this.isDefault,
    upiId: upiId,
    showUpi: showUpi,
    showQr: showQr,
    qrUrl: qrUrl,
    qrSizePercent: qrSizePercent,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'bank_name': bankName,
    'account_holder_name': accountHolderName,
    'account_number': accountNumber,
    'ifsc_code': ifscCode,
    'is_default': isDefault,
    ..._paymentJson(),
  };

  Map<String, dynamic> _paymentJson() => {
    'upi_id': upiId.trim(),
    'show_upi': showUpi,
    'show_qr': showQr,
    'qr_url': hasQrImage ? qrUrl!.trim() : null,
    'qr_size_percent': qrSizePercent,
  };

  /// [fallback] fills the payment fields when [j] predates per-account QR/UPI
  /// (no `show_upi` key).
  factory BankAccountData.fromJson(
    Map<String, dynamic> j, {
    PaymentFallback? fallback,
  }) {
    final hasPayment = j.containsKey('show_upi') || j.containsKey('show_qr');
    final f = hasPayment ? null : fallback;
    return BankAccountData(
      id: (j['id'] ?? j['account_id'] ?? '').toString(),
      bankName: (j['bank_name'] ?? '').toString(),
      accountHolderName: (j['account_holder_name'] ?? '').toString(),
      accountNumber: (j['account_number'] ?? '').toString(),
      ifscCode: (j['ifsc_code'] ?? '').toString(),
      isDefault: j['is_default'] == true,
      upiId: f?.upiId ?? (j['upi_id'] ?? '').toString(),
      showUpi: f?.showUpi ?? j['show_upi'] == true,
      showQr: f?.showQr ?? j['show_qr'] == true,
      qrUrl: f != null ? f.qrUrl : j['qr_url']?.toString(),
      qrSizePercent:
          f?.qrSizePercent ?? (j['qr_size_percent'] as num?)?.toInt() ?? 100,
    );
  }

  /// Short label for pickers: "State Bank of India  ••••3210".
  String get label {
    final n = accountNumber.trim();
    final tail = n.length > 4 ? n.substring(n.length - 4) : n;
    final name = bankName.trim().isEmpty ? 'Bank account' : bankName.trim();
    return tail.isEmpty ? name : '$name  ••••$tail';
  }
}

/// The accounts stored in [json]; when the firm has none stored yet, the single
/// legacy bank columns become account #1 (so nothing is lost on upgrade).
List<BankAccountData> parseBankAccounts(
  String? json, {
  String? legacyBankName,
  String? legacyAccountHolderName,
  String? legacyAccountNumber,
  String? legacyIfscCode,
  PaymentFallback? legacyPayment,
}) {
  var list = <BankAccountData>[];
  if (json != null && json.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) {
        // Entries saved before per-account QR/UPI: the firm-wide settings
        // belong to the default account, the others start with none.
        final maps = [
          for (final e in decoded)
            if (e is Map) Map<String, dynamic>.from(e),
        ];
        final defaultIdx = maps.indexWhere((m) => m['is_default'] == true);
        list = [
          for (var i = 0; i < maps.length; i++)
            BankAccountData.fromJson(
              maps[i],
              fallback: i == (defaultIdx < 0 ? 0 : defaultIdx)
                  ? (legacyPayment ?? const PaymentFallback())
                  : const PaymentFallback(),
            ),
        ];
      }
    } catch (_) {}
  }
  if (list.isEmpty &&
      ((legacyBankName ?? '').trim().isNotEmpty ||
          (legacyAccountNumber ?? '').trim().isNotEmpty)) {
    list = [
      BankAccountData(
        id: 'legacy',
        bankName: legacyBankName ?? '',
        accountHolderName: legacyAccountHolderName ?? '',
        accountNumber: legacyAccountNumber ?? '',
        ifscCode: legacyIfscCode ?? '',
        isDefault: true,
        upiId: legacyPayment?.upiId ?? '',
        showUpi: legacyPayment?.showUpi ?? false,
        showQr: legacyPayment?.showQr ?? false,
        qrUrl: legacyPayment?.qrUrl,
        qrSizePercent: legacyPayment?.qrSizePercent ?? 100,
      ),
    ];
  }
  return normalizeDefault(list);
}

/// Exactly one account flagged default (the first one if none / several are).
List<BankAccountData> normalizeDefault(List<BankAccountData> list) {
  if (list.isEmpty) return list;
  var idx = list.indexWhere((a) => a.isDefault);
  if (idx < 0) idx = 0;
  return [
    for (var i = 0; i < list.length; i++) list[i].copyWith(isDefault: i == idx),
  ];
}

BankAccountData? defaultBankAccount(List<BankAccountData> list) {
  if (list.isEmpty) return null;
  return list.firstWhere((a) => a.isDefault, orElse: () => list.first);
}

String encodeBankAccounts(List<BankAccountData> list) =>
    jsonEncode([for (final a in normalizeDefault(list)) a.toJson()]);

/// A comparable form of [list] that ignores the generated ids, used to tell
/// whether the user changed anything.
String bankAccountsSignature(List<BankAccountData> list) => jsonEncode([
  for (final a in normalizeDefault(list))
    [
      a.bankName.trim(),
      a.accountHolderName.trim(),
      a.accountNumber.trim(),
      a.ifscCode.trim(),
      a.isDefault,
      a.upiId.trim(),
      a.showUpi,
      a.showQr,
      a.hasQrImage ? a.qrUrl!.trim() : '',
      a.qrSizePercent,
    ],
]);

// ── Per-invoice snapshot (`invoice.bank_details`) ───────────────────────────

/// The frozen copy stored on an invoice.
String encodeBankSnapshot(BankAccountData a) => jsonEncode({
  'account_id': a.id,
  'bank_name': a.bankName.trim(),
  'account_holder_name': a.accountHolderName.trim(),
  'account_number': a.accountNumber.trim(),
  'ifsc_code': a.ifscCode.trim(),
  ...a._paymentJson(),
});

/// The copy frozen on an invoice. [fallback] fills QR/UPI for copies made
/// before they moved into the bank account.
BankAccountData? parseBankSnapshot(String? json, {PaymentFallback? fallback}) {
  if (json == null || json.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(json);
    if (decoded is Map) {
      final a = BankAccountData.fromJson(
        Map<String, dynamic>.from(decoded),
        fallback: fallback,
      );
      if (a.bankName.isEmpty &&
          a.accountNumber.isEmpty &&
          !a.showUpi &&
          !a.showQr) {
        return null;
      }
      return a;
    }
  } catch (_) {}
  return null;
}
