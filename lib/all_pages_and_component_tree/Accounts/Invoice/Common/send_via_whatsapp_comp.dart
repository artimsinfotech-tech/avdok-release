import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../../Global/functions/send_email_with_attachments.dart'
    show EmailAttachment;
import '../../../../Global/functions/whatsapp_share.dart';
import '../../../../Global/message_body/whatsapp_text_bodies.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/send_whatsapp_dialog.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';

/// Sends an invoice from the user's own WhatsApp (Android / iOS only; see
/// [WhatsAppShare]). The phone is prefilled from the client's record.
class SendViaWhatsAppComp {
  SendViaWhatsAppComp._();

  static bool get isSupported => WhatsAppShare.isSupported;

  static Future<bool?> show({
    required BuildContext context,
    Client? client,
    String? invoiceNumber,
    String? amount,
    Uint8List? pdfBytes,
  }) {
    final clientName = client?.name ?? 'Client';
    final number = invoiceNumber ?? '';

    String text(WhatsAppRequest req) {
      final firmDetails = Globals.firmDetails;
      final senderName = Globals.userDetails?.name?.trim();
      return invoiceWhatsAppText(
        clientName: clientName,
        invoiceNumber: number,
        amount: amount ?? '',
        firmName: firmDetails?.firmName ?? 'Our Firm',
        advocateName: (senderName == null || senderName.isEmpty)
            ? 'Advocate'
            : senderName,
        attached: req.includeFile,
        firmDetails: firmDetails,
        message: req.message,
      );
    }

    return SendWhatsAppDialog.show(
      context: context,
      infoLines: [
        if (invoiceNumber != null) 'Invoice: $invoiceNumber',
        if (client != null) 'Recipient: ${client.name ?? "Unknown Client"}',
      ],
      attachLabel: 'Attach PDF',
      previewText: text,
      onSend: (req, origin) async {
        if (req.includeFile && pdfBytes == null) {
          ToastService.show(
            'Could not prepare the invoice PDF',
            type: ToastType.error,
          );
          return false;
        }
        return WhatsAppShare.sharePdf(
          text: text(req),
          files: req.includeFile
              ? [EmailAttachment.pdf('$clientName ($number).pdf', pdfBytes!)]
              : const [],
          sharePositionOrigin: origin,
        );
      },
    );
  }
}

/// The client's own phone: contact number 1, else 2. Null when blank.
String? clientPhoneOf(Client? client) {
  if (client == null) return null;
  for (final n in [client.contactNumber1, client.contactNumber2]) {
    final v = n?.trim() ?? '';
    if (v.isNotEmpty) return v;
  }
  return null;
}
