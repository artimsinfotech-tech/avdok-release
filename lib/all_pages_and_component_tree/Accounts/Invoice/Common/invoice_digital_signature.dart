import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../../Global/widgets/digital_signature_flow.dart';
import '../../../../database/database.dart';
import '../../../Invoice_Layout/Function/generate_invoice_pdf.dart';

/// The invoice's "sign with DSC token" action for [PdfViewerWidget] and
/// [SendViaEmailComp], or null when the user may not use it (admins on the
/// Windows / macOS apps only).
Future<Uint8List?> Function(BuildContext context)? invoiceDigitalSignAction({
  required Invoice invoice,
  required Client client,
}) {
  if (!DigitalSignatureFlow.isAvailable) return null;
  return (context) => DigitalSignatureFlow.run(
    context,
    documentLabel: 'invoice',
    reason: 'Invoice ${invoice.invoiceNumber ?? ''}'.trim(),
    generate: (signer) => generateInvoicePdf(
      invoice: invoice,
      client: client,
      digitalSigner: signer,
    ),
  );
}
