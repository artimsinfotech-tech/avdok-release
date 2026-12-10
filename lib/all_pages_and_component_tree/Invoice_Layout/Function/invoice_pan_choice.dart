import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';

import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../Common/pan_visibility_dialog.dart';

/// Outcome of [chooseInvoicePanVisibility].
class InvoicePanChoice {
  /// The user dismissed the "show PAN?" pop-up: do not save.
  final bool cancelled;

  /// Value for `invoice.show_pan_number`, or null to leave the column
  /// untouched (the invoice then follows the layout's Show PAN setting).
  final bool? show;

  const InvoicePanChoice({this.cancelled = false, this.show});
}

/// Decides whether the PAN number is printed on an invoice. Call it right
/// before saving a new or edited invoice and put the result in
/// `show_pan_number`.
///
/// It only asks when the layout prints the PAN, is set to "ask while creating
/// invoice", and a PAN number is actually available (firm PAN or the layout's
/// custom PAN). Otherwise nothing is stored and the layout setting decides.
/// The previous answer (or "show") is pre-selected.
Future<InvoicePanChoice> chooseInvoicePanVisibility(
  BuildContext context, {
  required String firmId,
  String? invoiceId,
}) async {
  final db = AppDatabase.instance;
  InvoiceSetting? settings;
  bool? existing;
  try {
    settings =
        await (db.select(db.invoiceSettings)
              ..where(
                (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
              )
              ..limit(1))
            .getSingleOrNull();
    if (invoiceId != null) {
      existing =
          (await (db.select(
                db.invoices,
              )..where((t) => t.id.equals(invoiceId))).getSingleOrNull())
              ?.showPanNumber;
    }
  } catch (e) {
    debugPrint('chooseInvoicePanVisibility: could not read settings: $e');
    return const InvoicePanChoice();
  }
  if (settings == null ||
      settings.showPanNumber != true ||
      settings.askPanOnInvoice != true) {
    return const InvoicePanChoice();
  }

  // Same source rule as the PDF: the layout's custom PAN, else the firm's.
  final custom = settings.panNoSource == 'Custom'
      ? settings.panNumber?.trim()
      : null;
  final pan = (custom != null && custom.isNotEmpty)
      ? custom
      : (Globals.firmDetails?.pancardNumber ?? '').trim();
  if (pan.isEmpty) return const InvoicePanChoice();

  if (!context.mounted) return const InvoicePanChoice(cancelled: true);
  final answer = await showPanVisibilityDialog(
    context,
    panNumber: pan,
    initialShow: existing ?? true,
  );
  if (answer == null) return const InvoicePanChoice(cancelled: true);
  return InvoicePanChoice(show: answer);
}
