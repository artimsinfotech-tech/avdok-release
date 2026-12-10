/// The `ms-windows-store://` address that opens the Microsoft Store app on the
/// product behind [link], or null when [link] names no Store product.
///
/// [link] is what is stored in `downloads.windows_download_link`: a Store web
/// address (`https://apps.microsoft.com/detail/9NBLGGH4NNS1`,
/// `https://www.microsoft.com/store/productId/9NBLGGH4NNS1`,
/// `https://get.microsoft.com/installer/download/9NBLGGH4NNS1`, …) or already
/// a `ms-windows-store://pdp/?productid=…` address. The product id is the
/// 12-character code in any of them. Ported from Qodart.
String? microsoftStoreUri(String link) {
  final uri = Uri.tryParse(link.trim());
  if (uri == null) return null;
  if (uri.scheme == 'ms-windows-store') return uri.toString();
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  final host = uri.host.toLowerCase();
  if (host != 'apps.microsoft.com' &&
      host != 'www.microsoft.com' &&
      host != 'microsoft.com' &&
      host != 'get.microsoft.com') {
    return null;
  }
  for (final segment in uri.pathSegments.reversed) {
    if (RegExp(r'^[0-9A-Za-z]{12}$').hasMatch(segment) &&
        RegExp(r'\d').hasMatch(segment)) {
      return 'ms-windows-store://pdp/?productid=${segment.toUpperCase()}';
    }
  }
  return null;
}
