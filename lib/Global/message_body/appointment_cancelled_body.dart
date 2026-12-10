import 'dart:convert';

import '../../models/firm_model.dart';
import 'appointment_email_signature.dart';

String appointmentCancelledTemplate({
  required String customerName,
  required String appointmentDate,
  required String startTime,
  required String endTime,
  required String firmName,
  required String advocateName,
  FirmModel? firmDetails,
}) {
  final safeFirmName = htmlEscape.convert(firmName.trim());
  final signature = appointmentEmailSignature(
    firmName: firmName,
    advocateName: advocateName,
    firmDetails: firmDetails,
  );
  return '''<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8" />
  <title>Appointment Cancelled - $safeFirmName</title>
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
              Dear <strong>$customerName</strong>,<br><br>
              This is to confirm that your appointment scheduled for <strong>$appointmentDate</strong> from <strong>$startTime</strong> to <strong>$endTime</strong> with <strong>$firmName</strong>, Advocate <strong>$advocateName</strong> has been cancelled.
            </td>
          </tr>

          <!-- Info -->
          <tr>
            <td style="font-size:13px; line-height:1.6; color:#333333; padding-bottom:16px;">
              If you would like to schedule a new appointment or have any questions, please do not hesitate to contact us.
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
