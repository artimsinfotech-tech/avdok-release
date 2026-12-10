import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../toast/toast_service.dart';
import 'send_email_with_attachments.dart'
    show EmailAttachment, safeAttachmentName;

/// "Send via WhatsApp" from the user's own WhatsApp. Nothing goes through
/// Avdok's servers and no WhatsApp Business API is involved.
///
/// Two ways in, because WhatsApp offers no single one that does both jobs:
///  * [sharePdf]: the system share sheet with the PDF (and text) attached.
///    The user picks WhatsApp and then the chat. A chat link cannot carry
///    a file, so this is the only way to attach the PDF.
///  * [openChat]: opens the chat with one number (`wa.me`) with the message
///    prefilled. No attachment.
///
/// Android and iOS only. The user presses Send inside WhatsApp, so Avdok has
/// no delivery status: callers must not report "sent".
class WhatsAppShare {
  WhatsAppShare._();

  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Turns what a user typed into digits with country code (what `wa.me`
  /// wants), or null when it cannot be a phone number. A bare 10-digit
  /// number is taken as Indian (+91).
  static String? normalizePhone(String? raw) {
    var s = raw?.trim() ?? '';
    if (s.isEmpty) return null;
    final international = s.startsWith('+') || s.startsWith('00');
    var digits = s.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return null;
    if (s.startsWith('00')) digits = digits.substring(2);
    if (!international) {
      digits = digits.replaceFirst(RegExp(r'^0+'), '');
      if (digits.length == 10) digits = '91$digits';
    }
    return (digits.length >= 10 && digits.length <= 15) ? digits : null;
  }

  /// Shows the share sheet with [files] and [text]; the user picks WhatsApp.
  /// Returns true once the sheet was shown, false when it could not be (the
  /// user has been told why). [sharePositionOrigin] anchors it on iPad.
  static Future<bool> sharePdf({
    required String text,
    required List<EmailAttachment> files,
    Rect? sharePositionOrigin,
  }) async {
    if (!isSupported) return false;
    try {
      final dir = await getTemporaryDirectory();
      final shared = <XFile>[];
      for (final a in files) {
        final file = File(p.join(dir.path, safeAttachmentName(a.filename)));
        await file.writeAsBytes(a.bytes, flush: true);
        shared.add(XFile(file.path, mimeType: a.contentType));
      }
      await SharePlus.instance.share(
        ShareParams(
          text: text,
          files: shared.isEmpty ? null : shared,
          sharePositionOrigin: sharePositionOrigin,
        ),
      );
      return true;
    } catch (e) {
      debugPrint('WhatsApp share failed: $e');
      ToastService.show('Could not open WhatsApp', type: ToastType.error);
      return false;
    }
  }

  /// Opens the WhatsApp chat with [phone] (any format, see
  /// [normalizePhone]) and [text] prefilled. No attachment.
  static Future<bool> openChat({
    required String phone,
    required String text,
  }) async {
    if (!isSupported) return false;
    final number = normalizePhone(phone);
    if (number == null) {
      ToastService.show('Enter a valid phone number', type: ToastType.error);
      return false;
    }
    try {
      final uri = Uri.parse(
        'https://wa.me/$number?text=${Uri.encodeComponent(text)}',
      );
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) {
        ToastService.show('Could not open WhatsApp', type: ToastType.error);
      }
      return ok;
    } catch (e) {
      debugPrint('Open WhatsApp chat failed: $e');
      ToastService.show('Could not open WhatsApp', type: ToastType.error);
      return false;
    }
  }
}
