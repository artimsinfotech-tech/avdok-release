import 'package:material_ui/material_ui.dart';
import '../../services/image_cache/storage_image_cache.dart';
import '../../services/supabase_storage_service.dart';
import 'pdf_viewer.dart';

/// Opens the appropriate viewer based on file extension.
/// PDF → PdfViewerWidget dialog
/// JPG/PNG → ImageViewerDialog (styled like PdfViewerWidget)
///
/// Files live in a private bucket and are only readable by signed-in users.
void openFileViewer(
  BuildContext context,
  String url, {
  String title = 'Attachment',
}) {
  final resolvedUrl = resolveStorageUrl(url);
  final lower = url.toLowerCase();
  final isImage =
      lower.contains('.jpg') ||
      lower.contains('.jpeg') ||
      lower.contains('.png');

  showDialog(
    context: context,
    builder: (_) => isImage
        ? _ImageViewerDialog(url: resolvedUrl, title: title)
        : PdfViewerWidget(pdfUrl: resolvedUrl, title: title),
  );
}

/// Resolves a stored file reference (URL or bare object key) to the URL it is
/// fetched from.
///
/// - Files in the private storage bucket → the canonical `authenticated` URL.
///   It needs the user's access token: pass [storageHeadersFor] (or use
///   [storageImageProvider]) when loading it.
/// - Anything else (legacy public files, external URLs) → returned as-is.
String resolveStorageUrl(String input) =>
    SupabaseStorageService.resolveUrl(input);

/// Headers needed to load [input] (a stored reference or a resolved URL), or
/// null when none are needed. Never attaches credentials to external hosts.
Map<String, String>? storageHeadersFor(String input) =>
    SupabaseStorageService.headersFor(resolveStorageUrl(input));

/// Image provider for a stored file reference (profile photos, firm logos,
/// signatures). Served from the persistent [StorageImageCache], so a photo
/// seen once shows up again offline and after a restart, on every platform.
ImageProvider storageImageProvider(String input) =>
    StorageImage(resolveStorageUrl(input));

class _ImageViewerDialog extends StatelessWidget {
  final String url;
  final String title;
  const _ImageViewerDialog({required this.url, required this.title});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 600;

    return Dialog(
      insetPadding: isMobile
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 24)
          : const EdgeInsets.all(24),
      backgroundColor: colorScheme.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: isMobile ? double.infinity : 650,
        height: isMobile ? screenHeight * 0.9 : screenHeight * 0.85,
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.3,
                ),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.image_outlined, color: colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colorScheme.outlineVariant),
            // Image content
            Expanded(
              child: InteractiveViewer(
                child: Center(
                  // Through the image cache: decrypts encrypted files.
                  child: Image(
                    image: storageImageProvider(url),
                    fit: BoxFit.contain,
                    loadingBuilder: (_, child, progress) => progress == null
                        ? child
                        : Center(
                            child: CircularProgressIndicator(
                              color: colorScheme.primary,
                            ),
                          ),
                    errorBuilder: (_, e, s) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.broken_image_outlined,
                          size: 48,
                          color: colorScheme.error,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Failed to load image',
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.error,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
