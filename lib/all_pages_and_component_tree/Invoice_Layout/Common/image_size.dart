/// Display size of the invoice images (firm logo, signature, payment QR) as a
/// percentage of their default size. One definition shared by the settings
/// screen, the live preview and the PDF so they always agree.
const int kImageSizeDefault = 100;
const int kImageSizeMin = 50;
const int kImageSizeMax = 200;
const int kImageSizeStep = 10;

/// A stored percentage (null / out of range tolerated) as a valid one.
int normalizeImageSize(int? percent) =>
    (percent ?? kImageSizeDefault).clamp(kImageSizeMin, kImageSizeMax);

/// [base] (the default size, in points) scaled by [percent].
double scaledImageSize(double base, int? percent) =>
    base * normalizeImageSize(percent) / 100;

// ── Bottom row layout (bank details + payment QR | signature) ───────────────
// The payment block (QR / UPI) sits inside the bank-details card, right of a
// vertical divider. Larger images must never squash the bank details, so when
// the card would get less than [kBankBoxMinWidth] for the bank column beside
// the signature it moves onto its own full-width row above it. Used by both
// the preview and the PDF.

/// Invoice content width: A4 (595) minus the 32pt margin on both sides.
const double kInvoiceContentWidth = 595.0 - 64;
const double kBankBoxMinWidth = 200;

/// Width of the "Scan to pay" block; it grows with the QR code. Includes 24pt
/// of padding (a standalone box) or the divider gap (inside the bank card).
double paymentBoxWidth(int? qrPercent) {
  final needed = scaledImageSize(84, qrPercent) + 24;
  return needed > 130 ? needed : 130;
}

/// Width of the signature block; it grows with a signature image.
double signatureBoxWidth({required bool hasImage, int? percent}) =>
    hasImage ? scaledImageSize(140, percent) : 140;

/// Whether the bank card must sit on its own row. [paymentWidth] /
/// [signatureWidth] are 0 for a block that is not shown. The payment block
/// is inside the bank card, so it widens the card instead of sitting beside it.
bool bankDetailsOnOwnRow({
  required bool showBankDetails,
  required double paymentWidth,
  required double signatureWidth,
}) {
  if (!showBankDetails) return false;
  if (signatureWidth <= 0) return false;
  final cardMinWidth = kBankBoxMinWidth + (paymentWidth > 0 ? paymentWidth : 0);
  return kInvoiceContentWidth - (signatureWidth + 24) < cardMinWidth;
}
