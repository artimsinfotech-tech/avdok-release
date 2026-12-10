import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../../Global/functions/email_recipient_memory.dart';
import '../../../../Global/functions/mail_app_share.dart';
import '../../../../Global/functions/send_email_with_attachments.dart';
import '../../../../Global/message_body/invoice_generated_body.dart';
import '../../../../Global/message_body/mail_app_text_bodies.dart';
import '../../../../Global/widgets/send_email_dialog.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';

/// Sends an invoice by email. The invoice always goes as a PDF; the user
/// can add a message. The address is prefilled with the last one used for
/// this client, else the client's own email.
class SendViaEmailComp {
  SendViaEmailComp._();

  static Future<bool?> show({
    required BuildContext context,
    String? clientId,
    Client? client,
    String? invoiceNumber,
    String? amount,
    Uint8List? pdfBytes,
    // Offers "Digitally sign the PDF": runs the DSC flow and returns the
    // signed PDF, or null when cancelled / failed (already shown).
    Future<Uint8List?> Function(BuildContext context)? signPdf,
  }) async {
    var resolved = client;
    if (resolved == null && clientId != null) {
      try {
        final db = AppDatabase.instance;
        resolved = await (db.select(
          db.clients,
        )..where((t) => t.id.equals(clientId))).getSingleOrNull();
      } catch (e) {
        debugPrint('Failed to load client for email: $e');
      }
    }
    if (!context.mounted) return null;

    final recipient = resolved;
    final scopeId = recipient?.id ?? clientId;
    final clientName = recipient?.name ?? 'Client';

    return SendEmailDialog.show(
      context: context,
      infoLines: [
        if (invoiceNumber != null) 'Invoice: $invoiceNumber',
        if (recipient != null)
          'Recipient: ${recipient.name ?? "Unknown Client"}',
      ],
      // Cash Ledger bills have no client (empty id): each bill is a different
      // buyer, so the address is remembered per bill, never shared.
      rememberScope: (recipient != null && recipient.id.isEmpty)
          ? 'cash-ledger-bill:${invoiceNumber ?? 'unknown'}'
          : scopeId == null
              ? 'client:unknown'
              : EmailRecipientMemory.clientScope(scopeId),
      defaultEmail: clientEmailOf(recipient),
      successMessagePrefix: 'Invoice sent',
      showDigitalSignatureOption: signPdf != null,
      signedSuccessMessagePrefix: 'Digitally signed invoice sent',
      onSend: (req) async {
        var attachment = pdfBytes;
        if (req.digitallySign && signPdf != null) {
          if (!context.mounted) return null;
          attachment = await signPdf(context);
          if (attachment == null) return null;
        }

        final firmDetails = Globals.firmDetails;
        final firmName = firmDetails?.firmName ?? 'Our Firm';
        final senderName = Globals.userDetails?.name?.trim();
        final number = invoiceNumber ?? '';

        final html = invoiceGeneratedTemplate(
          clientName: clientName,
          invoiceNumber: number,
          amount: amount ?? '',
          firmName: firmName,
          advocateName: (senderName == null || senderName.isEmpty)
              ? 'Advocate'
              : senderName,
          firmDetails: firmDetails,
          message: req.message,
        );

        return sendEmailWithAttachments(
          to: req.email,
          subject: 'Invoice $number from $firmName',
          html: html,
          attachments: [
            if (attachment != null)
              EmailAttachment.pdf('$clientName ($number).pdf', attachment),
          ],
        );
      },
      // Opens the user's own mail app (Android / iOS), prefilled.
      onOpenMailApp: (req, shareOrigin) {
        final firmDetails = Globals.firmDetails;
        final firmName = firmDetails?.firmName ?? 'Our Firm';
        final senderName = Globals.userDetails?.name?.trim();
        final number = invoiceNumber ?? '';

        return MailAppShare.open(
          to: req.email,
          subject: 'Invoice $number from $firmName',
          body: invoiceMailText(
            clientName: clientName,
            invoiceNumber: number,
            amount: amount ?? '',
            firmName: firmName,
            advocateName: (senderName == null || senderName.isEmpty)
                ? 'Advocate'
                : senderName,
            firmDetails: firmDetails,
            message: req.message,
          ),
          attachments: [
            if (pdfBytes != null)
              EmailAttachment.pdf('$clientName ($number).pdf', pdfBytes),
          ],
          sharePositionOrigin: shareOrigin,
        );
      },
    );
  }
}

/// The email on a client's record: the referring firm's for referred
/// clients, else the client's own. Null when blank.
String? clientEmailOf(Client? client) {
  if (client == null) return null;
  final email = client.clientSource == 'Referred'
      ? client.refFirmEmail
      : client.email;
  final value = email?.trim() ?? '';
  return value.isEmpty ? null : value;
}
