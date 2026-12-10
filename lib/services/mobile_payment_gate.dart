import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../Global/toast/toast_service.dart';

/// Subscription payments are not taken inside the Android and iOS apps.
///
/// Plans are paid for in the desktop apps (macOS / Windows) or on the web.
/// On a phone the app never shows plan prices, checkout or "pay" buttons; it
/// only tells the user where payments live and, when
/// [kMobileOpenWebsiteButton] is on, offers one button that opens the website
/// in the phone's browser.
///
/// Every payment entry point checks [paymentsHandledOutsideApp] first:
///  * `showSubscriptionListDialog` / `showSelectedSubSummeryDialog`
///  * `PaymentHistoryCard` ("Continue to Pay")
///  * `SubscriptionPhonePage` (Change Plan / Renew)
///  * the expired-plan dialog

/// Single switch for the "Open in browser" button on Android / iOS.
///
/// Turn this off (the notice stays, the button goes) if a store reviewer
/// objects to an in-app link to the website's payment page.
const bool kMobileOpenWebsiteButton = true;

/// Where the "Open in browser" button sends people.
const String kPaymentsWebsiteUrl = 'https://app.avdok.com';

const String kPaymentsNotice =
    'Payments are only available in the desktop apps and on the web.';

/// True on Android and iOS, where in-app payments are not offered.
bool get paymentsHandledOutsideApp =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS);

/// Opens the website in the phone's browser.
Future<void> openPaymentsWebsite() async {
  try {
    final ok = await launchUrl(
      Uri.parse(kPaymentsWebsiteUrl),
      mode: LaunchMode.externalApplication,
    );
    if (!ok) {
      ToastService.show('Could not open the browser', type: ToastType.error);
    }
  } catch (_) {
    ToastService.show('Could not open the browser', type: ToastType.error);
  }
}

/// Explains where payments live and (optionally) offers the website button.
Future<void> showPaymentsOnWebsiteDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Payments'),
      content: const Text(kPaymentsNotice),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Close'),
        ),
        if (kMobileOpenWebsiteButton)
          FilledButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              openPaymentsWebsite();
            },
            icon: const Icon(Icons.open_in_browser_rounded, size: 18),
            label: const Text('Open in browser'),
          ),
      ],
    ),
  );
}
