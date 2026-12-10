import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';

import '../../../../database/database.dart';
import '../Common/bank_account_picker_dialog.dart';
import '../Common/bank_accounts.dart';

/// Outcome of [chooseInvoiceBankDetails].
class InvoiceBankChoice {
  /// The user dismissed the "which bank account?" pop-up: do not save.
  final bool cancelled;

  /// JSON for `invoice.bank_details`, or null to leave the column untouched.
  final String? snapshotJson;

  const InvoiceBankChoice({this.cancelled = false, this.snapshotJson});
}

/// Decides which bank account an invoice is saved with. Call it right before
/// saving a new or edited invoice and put the result in `bank_details`.
///
///  * The firm has no account, or neither the bank details nor any account's
///    payment QR / UPI is printed → nothing is stored (null snapshot).
///  * "Select bank account while creating invoice" on and the firm has more
///    than one account → a pop-up asks which one (the invoice's current
///    account, or the default, is pre-selected).
///  * Otherwise the invoice keeps the copy it already has, or gets the
///    default account's details if it has none yet.
///
/// The stored copy is frozen: later edits to the layout's accounts never change
/// an invoice that already has one.
Future<InvoiceBankChoice> chooseInvoiceBankDetails(
  BuildContext context, {
  required String firmId,
  String? invoiceId,
}) async {
  final db = AppDatabase.instance;
  InvoiceSetting? settings;
  String? existingSnapshot;
  try {
    settings =
        await (db.select(db.invoiceSettings)
              ..where(
                (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
              )
              ..limit(1))
            .getSingleOrNull();
    if (invoiceId != null) {
      existingSnapshot = (await (db.select(
        db.invoices,
      )..where((t) => t.id.equals(invoiceId))).getSingleOrNull())?.bankDetails;
    }
  } catch (e) {
    debugPrint('chooseInvoiceBankDetails: could not read settings: $e');
    return const InvoiceBankChoice();
  }
  if (settings == null) return const InvoiceBankChoice();

  final accounts = parseBankAccounts(
    settings.bankAccounts,
    legacyBankName: settings.bankName,
    legacyAccountHolderName: settings.accountHolderName,
    legacyAccountNumber: settings.accountNumber,
    legacyIfscCode: settings.ifscCode,
    legacyPayment: PaymentFallback(
      upiId: settings.upiId ?? '',
      showUpi: settings.showPaymentUpi ?? false,
      showQr: settings.showPaymentQr ?? false,
      qrUrl: settings.paymentQrUrl,
      qrSizePercent: settings.paymentQrSizePercent ?? 100,
    ),
  );
  if (accounts.isEmpty) return const InvoiceBankChoice();
  // The account decides the bank details AND the payment QR / UPI on the
  // bill, so it matters if either of them is printed.
  final printsSomething =
      settings.showBankDetails != false ||
      accounts.any((a) => a.showUpi || a.showQr);
  if (!printsSomething) return const InvoiceBankChoice();

  final existing = parseBankSnapshot(existingSnapshot);
  final fallback = defaultBankAccount(accounts)!;

  if (settings.selectBankOnInvoice == true && accounts.length > 1) {
    if (!context.mounted) return const InvoiceBankChoice(cancelled: true);
    final preselected = accounts.firstWhere(
      (a) => existing != null && a.id == existing.id,
      orElse: () => fallback,
    );
    final picked = await showBankAccountPicker(
      context,
      accounts: accounts,
      selectedId: preselected.id,
    );
    if (picked == null) return const InvoiceBankChoice(cancelled: true);
    return InvoiceBankChoice(snapshotJson: encodeBankSnapshot(picked));
  }

  if (existing != null) return const InvoiceBankChoice(); // keep frozen copy
  return InvoiceBankChoice(snapshotJson: encodeBankSnapshot(fallback));
}
