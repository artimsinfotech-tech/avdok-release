import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_email_sender/flutter_email_sender.dart' as fes;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../toast/toast_service.dart';
import 'send_email_with_attachments.dart'
    show EmailAttachment, safeAttachmentName;

/// "Send from my own email": opens the user's mail app (Gmail, Apple Mail,
/// Outlook, ...) with the recipient, subject, message and attachments
/// already filled in. The user presses Send there, so the mail goes out from
/// their own account. This sits next to, and never replaces, the server-side
/// `send_email` flow in `send_email_with_attachments.dart`.
///
/// Android and iOS only. Nothing is sent by Avdok, so there is no delivery
/// status: callers must not report "sent".
class MailAppShare {
  MailAppShare._();

  /// The option is only offered on phones/tablets. Web and desktop mail
  /// links cannot carry attachments.
  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Opens the mail app. Returns true once the composer (or, on an iPhone
  /// with no Apple Mail account, the share sheet) was shown; false when it
  /// could not be opened — the user has already been told why.
  ///
  /// [body] is plain text: mail links and Gmail do not render HTML.
  /// [sharePositionOrigin] anchors the share sheet on iPad.
  static Future<bool> open({
    required String to,
    required String subject,
    required String body,
    List<EmailAttachment> attachments = const [],
    Rect? sharePositionOrigin,
  }) async {
    if (!isSupported) return false;

    try {
      final caps = await fes.FlutterEmailSender.getCapabilities();
      if (caps.canSend && (attachments.isEmpty || caps.supportsAttachments)) {
        await fes.FlutterEmailSender.send(
          fes.Email(
            recipients: [to],
            subject: subject,
            body: body,
            attachments: [
              for (final a in attachments)
                fes.EmailAttachment.data(
                  a.bytes,
                  fileName: safeAttachmentName(a.filename),
                  mimeType: a.contentType,
                ),
            ],
          ),
        );
        return true;
      }
    } on fes.FlutterEmailSenderNotAvailableException catch (e) {
      debugPrint('Mail composer not available, using share sheet: $e');
    } on fes.FlutterEmailSenderUnsupportedFeatureException catch (e) {
      debugPrint('Mail composer lacks a feature, using share sheet: $e');
    } catch (e) {
      debugPrint('Open mail app failed: $e');
      ToastService.show('Could not open the email app', type: ToastType.error);
      return false;
    }

    return _shareSheet(
      to: to,
      subject: subject,
      body: body,
      attachments: attachments,
      sharePositionOrigin: sharePositionOrigin,
    );
  }

  /// Fallback for an iPhone where Apple Mail has no account: the system
  /// composer is unavailable, but Gmail / Outlook appear in the share sheet
  /// and take the attachment. Those apps cannot be given a recipient, so
  /// the address is copied to the clipboard.
  static Future<bool> _shareSheet({
    required String to,
    required String subject,
    required String body,
    required List<EmailAttachment> attachments,
    Rect? sharePositionOrigin,
  }) async {
    try {
      final dir = await getTemporaryDirectory();
      final files = <XFile>[];
      for (final a in attachments) {
        final file = File(p.join(dir.path, safeAttachmentName(a.filename)));
        await file.writeAsBytes(a.bytes, flush: true);
        files.add(XFile(file.path, mimeType: a.contentType));
      }

      await Clipboard.setData(ClipboardData(text: to));
      ToastService.show(
        '$to copied. Paste it in the To field.',
        type: ToastType.success,
      );

      await SharePlus.instance.share(
        ShareParams(
          subject: subject,
          text: body,
          files: files.isEmpty ? null : files,
          sharePositionOrigin: sharePositionOrigin,
        ),
      );
      return true;
    } catch (e) {
      debugPrint('Share sheet failed: $e');
      ToastService.show('Could not open the email app', type: ToastType.error);
      return false;
    }
  }
}
