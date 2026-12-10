import '../../../../database/database.dart';

/// "Cash Ledger": a stand-in for walk-in / one-off buyers, so a bill can be
/// raised without creating a client first.
///
/// There is no client row behind it. A bill belongs to the Cash Ledger when
/// it has NO client (`invoice.client_id IS NULL`) and `sale_type = 'Cash'`.
/// Such a bill is always paid on the spot (it never adds to anyone's balance).
/// A subject is optional but helps to identify the bill later.
class CashLedger {
  CashLedger._();

  /// Shown wherever a client name would be.
  static const String name = 'Cash Ledger';

  /// Value the client picker returns when "Cash Ledger" is chosen.
  static const String pickerId = '__cash_ledger__';

  static const String saleType = 'Cash';

  /// Whether [invoice] belongs to the Cash Ledger.
  static bool isCashLedgerInvoice(Invoice invoice) =>
      invoice.clientId == null && invoice.saleType == saleType;

  /// Stand-in client for the PDF / e-mail code, which needs a [Client].
  static Client placeholderClient() => Client(
        id: '',
        createdAt: DateTime.now(),
        name: name,
        contactNumber1: null,
        contactNumber2: null,
        email: null,
        address: null,
        state: null,
        pincode: null,
        firmId: null,
        fathersName: null,
        spouseName: null,
        org: false,
        contactPersonNameForOrg: null,
        updatedAt: null,
        rowDeleted: false,
      );
}
