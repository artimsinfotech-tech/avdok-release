import 'dart:convert';

import '../../models/firm_model.dart';
import 'appointment_email_signature.dart';

/// Email body for a report sent from the Reports section.
String reportSharedTemplate({
  required String reportTitle,
  required String periodLabel,
  required String firmName,
  required String advocateName,
  required List<String> attachmentLabels,
  String? recipientName,
  String? message,
  FirmModel? firmDetails,
}) {
  final safeFirmName = htmlEscape.convert(firmName.trim());
  final safeTitle = htmlEscape.convert(reportTitle.trim());
  final safePeriod = htmlEscape.convert(periodLabel.trim());
  final name = recipientName?.trim() ?? '';
  final greeting = name.isEmpty
      ? 'Hello,'
      : 'Dear <strong>${htmlEscape.convert(name)}</strong>,';
  final attached = attachmentLabels.isEmpty
      ? ''
      : ' (${htmlEscape.convert(attachmentLabels.join(' and '))})';
  final signature = appointmentEmailSignature(
    firmName: firmName,
    advocateName: advocateName,
    firmDetails: firmDetails,
  );

  return '''<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8" />
  <title>$safeTitle - $safeFirmName</title>
</head>

<body style="margin:0; padding:0; background:#ffffff; font-family: Arial, Helvetica, sans-serif; color:#000000;">

  <table width="100%" cellpadding="0" cellspacing="0">
    <tr>
      <td align="center">
        <table width="480" cellpadding="0" cellspacing="0" style="padding:24px;">

          <!-- Brand -->
          <tr>
            <td style="font-size:18px; font-weight:bold; padding-bottom:16px;">
              $safeFirmName
            </td>
          </tr>

          <!-- Message -->
          <tr>
            <td style="font-size:14px; line-height:1.6; padding-bottom:16px;">
              $greeting<br><br>
              Please find attached the <strong>$safeTitle</strong> for <strong>$safePeriod</strong>$attached from <strong>$safeFirmName</strong>.
            </td>
          </tr>

          ${appointmentMessageBlock(message)}

          <!-- Info -->
          <tr>
            <td style="font-size:13px; line-height:1.6; color:#333333; padding-bottom:16px;">
              If you have any questions about this report, please do not hesitate to contact us.
            </td>
          </tr>

          <!-- Footer -->
          $signature

        </table>
      </td>
    </tr>
  </table>

  <!-- Unique identifier to prevent Gmail from clipping content -->
  <div style="display:none; font-size:1px; color:#ffffff; line-height:1px; max-height:0px; max-width:0px; opacity:0; overflow:hidden;">
    ${DateTime.now().millisecondsSinceEpoch}
  </div>

</body>
</html>
''';
}
