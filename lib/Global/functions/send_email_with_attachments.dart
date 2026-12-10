import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:avdok/services/email_quota.dart';

import 'save_file.dart' show kMimeXlsx;

const String kMimePdf = 'application/pdf';

class EmailAttachment {
  final String filename;
  final Uint8List bytes;
  final String contentType;

  const EmailAttachment({
    required this.filename,
    required this.bytes,
    required this.contentType,
  });

  factory EmailAttachment.pdf(String filename, Uint8List bytes) =>
      EmailAttachment(filename: filename, bytes: bytes, contentType: kMimePdf);

  factory EmailAttachment.xlsx(String filename, Uint8List bytes) =>
      EmailAttachment(filename: filename, bytes: bytes, contentType: kMimeXlsx);
}

/// Strips characters that are not allowed in file names.
String safeAttachmentName(String name) =>
    name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

/// Sends an HTML email through the `send_email` edge function.
/// Returns true when the function answered 200, false on failure, and null
/// when the firm's monthly email limit (or an inactive plan) stopped it: the
/// reason has already been shown, so callers such as SendEmailDialog should
/// stay quiet.
Future<bool?> sendEmailWithAttachments({
  required String to,
  required String subject,
  required String html,
  List<EmailAttachment> attachments = const [],
}) async {
  final body = <String, dynamic>{
    'to': to,
    'subject': subject,
    'html': html,
    'skip_user_check': true,
    if (attachments.isNotEmpty)
      'attachments': [
        for (final a in attachments)
          {
            'filename': safeAttachmentName(a.filename),
            'content': base64Encode(a.bytes),
            'encoding': 'base64',
            'contentType': a.contentType,
          },
      ],
  };

  try {
    final response = await Supabase.instance.client.functions.invoke(
      'send_email',
      body: body,
    );
    return response.status == 200;
  } on FunctionException catch (e) {
    if (EmailQuota.handleSendError(e)) return null;
    rethrow;
  }
}
