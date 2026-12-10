import '../../models/firm_model.dart';

/// Short plain-text messages for "Send via WhatsApp" (see `WhatsAppShare`).
/// `*text*` is WhatsApp's bold.

String _signature({
  required String firmName,
  required String advocateName,
  FirmModel? firmDetails,
}) {
  final phone = firmDetails?.phone?.trim() ?? '';
  return [
    'Regards,',
    advocateName.trim(),
    firmName.trim(),
    if (phone.isNotEmpty) 'Phone: $phone',
  ].join('\n');
}

String _messageBlock(String? message) {
  final text = message?.trim() ?? '';
  return text.isEmpty ? '' : '$text\n\n';
}

String invoiceWhatsAppText({
  required String clientName,
  required String invoiceNumber,
  required String amount,
  required String firmName,
  required String advocateName,
  required bool attached,
  FirmModel? firmDetails,
  String? message,
}) {
  return 'Dear $clientName,\n\n'
      '$firmName has generated a bill of amount *Rs. $amount* '
      '(Invoice No: $invoiceNumber).\n\n'
      '${attached ? 'Please find the invoice copy attached.\n\n' : ''}'
      '${_messageBlock(message)}'
      '${_signature(firmName: firmName, advocateName: advocateName, firmDetails: firmDetails)}';
}

String reportWhatsAppText({
  required String reportTitle,
  required String periodLabel,
  required String firmName,
  required String advocateName,
  required bool attached,
  String? recipientName,
  FirmModel? firmDetails,
  String? message,
}) {
  final name = recipientName?.trim() ?? '';
  return '${name.isEmpty ? 'Hello' : 'Dear $name'},\n\n'
      '$firmName is sharing the *$reportTitle* for $periodLabel with you.\n\n'
      '${attached ? 'Please find the report attached.\n\n' : ''}'
      '${_messageBlock(message)}'
      '${_signature(firmName: firmName, advocateName: advocateName, firmDetails: firmDetails)}';
}
