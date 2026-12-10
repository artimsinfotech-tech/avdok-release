import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../../Global/Components/section_card.dart';
import '../../../../Global/functions/email_recipient_memory.dart';
import '../../../../Global/functions/mail_app_share.dart';
import '../../../../Global/functions/send_email_with_attachments.dart';
import '../../../../Global/functions/whatsapp_share.dart';
import '../../../../Global/message_body/mail_app_text_bodies.dart';
import '../../../../Global/message_body/report_shared_body.dart';
import '../../../../Global/message_body/whatsapp_text_bodies.dart';
import '../../../../Global/widgets/send_email_dialog.dart';
import '../../../../Global/widgets/send_whatsapp_dialog.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';

/// The current firm's database record, for report PDF headers.
Future<Firm?> loadReportFirmRecord() async {
  final firmId = Globals.firmDetails?.id;
  if (firmId == null) return null;
  try {
    final db = AppDatabase.instance;
    return await (db.select(
      db.firms,
    )..where((t) => t.id.equals(firmId))).getSingleOrNull();
  } catch (e) {
    debugPrint('Error fetching firm details: $e');
    return null;
  }
}

/// "Send via Email" button that sits next to a report's PDF / Excel
/// buttons. Opens [SendEmailDialog]; when both [buildPdf] and [buildExcel]
/// are given the user picks PDF, Excel or both. Files are built only when
/// the user presses Send.
///
/// On Android / iOS a "Send via WhatsApp" button appears beside it (see
/// [WhatsAppShare]); it shares the same files from the user's own WhatsApp.
class ReportEmailButton extends StatelessWidget {
  final String reportTitle;
  final String periodLabel;

  /// Who the address is remembered for — see [EmailRecipientMemory].
  final String rememberScope;

  /// Address on the record (client / employee), used when nothing has
  /// been remembered yet.
  final String? defaultEmail;

  /// Shown in the dialog and used in the greeting.
  final String? recipientName;

  /// Phone on the record (client), prefilled in the WhatsApp dialog.
  final String? defaultPhone;

  final String? pdfFileName;
  final Future<Uint8List> Function()? buildPdf;
  final String? excelFileName;
  final Uint8List Function()? buildExcel;

  /// Runs before the email dialog opens (e.g. to ask which columns to
  /// include). Returning false cancels.
  final Future<bool> Function()? beforeOpen;

  const ReportEmailButton({
    super.key,
    required this.reportTitle,
    required this.periodLabel,
    this.rememberScope = EmailRecipientMemory.reportsScope,
    this.defaultEmail,
    this.recipientName,
    this.defaultPhone,
    this.pdfFileName,
    this.buildPdf,
    this.excelFileName,
    this.buildExcel,
    this.beforeOpen,
  }) : assert(buildPdf != null || buildExcel != null);

  bool get _hasPdf => buildPdf != null;
  bool get _hasExcel => buildExcel != null;

  /// The PDF / Excel files the user chose; built only on Send.
  Future<({List<EmailAttachment> files, bool pdf, bool excel})> _attachments(
    SendEmailRequest req,
  ) async {
    final wantPdf = _hasPdf && (!_hasExcel || req.format.includesPdf);
    final wantExcel = _hasExcel && (!_hasPdf || req.format.includesExcel);

    final files = <EmailAttachment>[
      if (wantPdf)
        EmailAttachment.pdf(
          _withExt(pdfFileName ?? '$reportTitle ($periodLabel)', '.pdf'),
          await buildPdf!(),
        ),
      if (wantExcel)
        EmailAttachment.xlsx(
          _withExt(excelFileName ?? '$reportTitle ($periodLabel)', '.xlsx'),
          buildExcel!(),
        ),
    ];
    return (files: files, pdf: wantPdf, excel: wantExcel);
  }

  Future<bool?> _send(SendEmailRequest req) async {
    final built = await _attachments(req);
    final wantPdf = built.pdf;
    final wantExcel = built.excel;

    final firmDetails = Globals.firmDetails;
    final firmName = firmDetails?.firmName ?? 'Our Firm';
    final senderName = Globals.userDetails?.name?.trim();

    final html = reportSharedTemplate(
      reportTitle: reportTitle,
      periodLabel: periodLabel,
      firmName: firmName,
      advocateName: (senderName == null || senderName.isEmpty)
          ? 'Advocate'
          : senderName,
      attachmentLabels: [if (wantPdf) 'PDF', if (wantExcel) 'Excel'],
      recipientName: recipientName,
      message: req.message,
      firmDetails: firmDetails,
    );

    return sendEmailWithAttachments(
      to: req.email,
      subject: '$reportTitle ($periodLabel) from $firmName',
      html: html,
      attachments: built.files,
    );
  }

  /// "Send from my email app": same content, opened in the user's own mail
  /// app (Android / iOS) instead of being sent by Avdok.
  Future<bool> _openMailApp(SendEmailRequest req, Rect? shareOrigin) async {
    final built = await _attachments(req);

    final firmDetails = Globals.firmDetails;
    final firmName = firmDetails?.firmName ?? 'Our Firm';
    final senderName = Globals.userDetails?.name?.trim();

    return MailAppShare.open(
      to: req.email,
      subject: '$reportTitle ($periodLabel) from $firmName',
      body: reportMailText(
        reportTitle: reportTitle,
        periodLabel: periodLabel,
        firmName: firmName,
        advocateName: (senderName == null || senderName.isEmpty)
            ? 'Advocate'
            : senderName,
        attachmentLabels: [if (built.pdf) 'PDF', if (built.excel) 'Excel'],
        recipientName: recipientName,
        message: req.message,
        firmDetails: firmDetails,
      ),
      attachments: built.files,
      sharePositionOrigin: shareOrigin,
    );
  }

  /// "Send via WhatsApp": the user's own WhatsApp (Android / iOS), nothing
  /// is sent by Avdok.
  Future<void> _openWhatsApp(BuildContext context) async {
    final before = beforeOpen;
    if (before != null && !await before()) return;
    if (!context.mounted) return;

    final firmDetails = Globals.firmDetails;
    final firmName = firmDetails?.firmName ?? 'Our Firm';
    final senderName = Globals.userDetails?.name?.trim();

    String text(WhatsAppRequest req) =>
        reportWhatsAppText(
          reportTitle: reportTitle,
          periodLabel: periodLabel,
          firmName: firmName,
          advocateName: (senderName == null || senderName.isEmpty)
              ? 'Advocate'
              : senderName,
          attached: req.includeFile,
          recipientName: recipientName,
          firmDetails: firmDetails,
          message: req.message,
        );

    await SendWhatsAppDialog.show(
      context: context,
      title: 'WhatsApp Report',
      infoLines: [
        'Report: $reportTitle',
        'Period: $periodLabel',
        if (recipientName != null && recipientName!.trim().isNotEmpty)
          'Recipient: $recipientName',
      ],
      showFormatChoice: _hasPdf && _hasExcel,
      attachLabel: 'Attach report',
      previewText: text,
      onSend: (req, origin) async {
        final files = req.includeFile
            ? (await _attachments(
                SendEmailRequest(
                  email: '',
                  message: req.message,
                  format: req.format,
                ),
              )).files
            : const <EmailAttachment>[];
        return WhatsAppShare.sharePdf(
          text: text(req),
          files: files,
          sharePositionOrigin: origin,
        );
      },
    );
  }

  static String _withExt(String name, String ext) =>
      name.toLowerCase().endsWith(ext) ? name : '$name$ext';

  @override
  Widget build(BuildContext context) {
    final email = _emailButton(context);
    if (!WhatsAppShare.isSupported) return email;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        email,
        const SizedBox(width: 8),
        SectionCardActionButton(
          icon: kWhatsAppIcon,
          tooltip: 'Send via WhatsApp',
          color: kWhatsAppGreen,
          onPressed: () => _openWhatsApp(context),
        ),
      ],
    );
  }

  Widget _emailButton(BuildContext context) {
    return SectionCardActionButton(
      icon: Icons.forward_to_inbox_rounded,
      tooltip: 'Send via Email',
      color: Colors.blue,
      onPressed: () async {
        if (!Globals.checkInternetWithToast()) return;
        final before = beforeOpen;
        if (before != null && !await before()) return;
        if (!context.mounted) return;
        SendEmailDialog.show(
          context: context,
          title: 'Email Report',
          infoLines: [
            'Report: $reportTitle',
            'Period: $periodLabel',
            if (recipientName != null && recipientName!.trim().isNotEmpty)
              'Recipient: $recipientName',
          ],
          rememberScope: rememberScope,
          defaultEmail: defaultEmail,
          showFormatChoice: _hasPdf && _hasExcel,
          successMessagePrefix: 'Report sent',
          onSend: _send,
          onOpenMailApp: _openMailApp,
        );
      },
    );
  }
}
