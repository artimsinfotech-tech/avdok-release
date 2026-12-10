import 'dart:convert';

import '../../models/firm_model.dart';
import 'appointment_email_signature.dart';

String appointmentRescheduledTemplate({
  required String customerName,
  required String oldAppointmentDate,
  required String oldStartTime,
  required String oldEndTime,
  required String newAppointmentDate,
  required String newStartTime,
  required String newEndTime,
  required String firmName,
  required String advocateName,
  FirmModel? firmDetails,
  String? message,
}) {
  final safeFirmName = htmlEscape.convert(firmName.trim());
  final signature = appointmentEmailSignature(
    firmName: firmName,
    advocateName: advocateName,
    firmDetails: firmDetails,
  );
  final messageBlock = appointmentMessageBlock(message);
  return '''<!DOCTYPE html>
<html>
<head>
  <meta charset="UTF-8" />
  <title>Appointment Rescheduled - $safeFirmName</title>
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
              Your appointment with <strong>$firmName</strong>, Advocate <strong>$advocateName</strong> has been rescheduled.
            </td>
          </tr>

          <!-- Old Appointment Details -->
          <tr>
            <td style="font-size:13px; line-height:1.6; color:#333333; padding-bottom:12px;">
              <strong>Previous Appointment:</strong><br>
              Date: $oldAppointmentDate<br>
              Time: $oldStartTime to $oldEndTime
            </td>
          </tr>

          <!-- New Appointment Details -->
          <tr>
            <td style="font-size:13px; line-height:1.6; color:#333333; padding-bottom:16px;">
              <strong>New Appointment:</strong><br>
              Date: $newAppointmentDate<br>
              Time: $newStartTime to $newEndTime
            </td>
          </tr>

          <!-- Customer message -->
          $messageBlock

          <!-- Info -->
          <tr>
            <td style="font-size:13px; line-height:1.6; color:#333333; padding-bottom:16px;">
              If you have any questions or need to make further changes to your appointment, please contact us at your earliest convenience.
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
