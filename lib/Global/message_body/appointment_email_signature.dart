import 'dart:convert';

import '../../models/firm_model.dart';

/// Optional personal message from the firm, rendered as its own email row.
/// Returns an empty string when [message] is null/blank. The text is
/// HTML-escaped and line breaks are preserved.
String appointmentMessageBlock(String? message) {
  final text = message?.trim() ?? '';
  if (text.isEmpty) return '';
  final safe = htmlEscape
      .convert(text)
      .replaceAll(RegExp(r'\r\n|\r|\n'), '<br>');
  return '''<tr>
            <td style="font-size:14px; line-height:1.6; padding-bottom:16px;">
              <strong>Message:</strong><br>
              $safe
            </td>
          </tr>''';
}

String appointmentEmailSignature({
  required String firmName,
  required String advocateName,
  FirmModel? firmDetails,
}) {
  final address =
      [
            firmDetails?.landmark,
            firmDetails?.city,
            firmDetails?.state,
            firmDetails?.pincode,
          ]
          .whereType<String>()
          .map((part) => part.trim())
          .where((part) => part.isNotEmpty)
          .join(', ');
  final contactLines = [
    address,
    if (firmDetails?.phone?.trim().isNotEmpty ?? false)
      'Phone: ${firmDetails!.phone!.trim()}',
    if (firmDetails?.email?.trim().isNotEmpty ?? false)
      'Email: ${firmDetails!.email!.trim()}',
    if (firmDetails?.website?.trim().isNotEmpty ?? false)
      'Website: ${firmDetails!.website!.trim()}',
  ].where((line) => line.isNotEmpty).map(htmlEscape.convert).join('<br>');

  return '''<tr>
            <td style="font-size:14px; line-height:1.6; border-top:1px solid #e0e0e0; padding-top:12px;">
              Regards,<br>
              <strong>${htmlEscape.convert(advocateName.trim())}</strong><br>
              <strong>${htmlEscape.convert(firmName.trim())}</strong>${contactLines.isEmpty ? '' : '<br>$contactLines'}
            </td>
          </tr>''';
}
