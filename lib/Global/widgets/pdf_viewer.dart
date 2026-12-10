import 'package:material_ui/material_ui.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../../services/supabase_storage_service.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import '../../services/digital_signature/token_service.dart'
    show DscErrorCode, DscException;
import '../toast/toast_service.dart';
import 'digital_signature_flow.dart';
import 'file_viewer.dart' show resolveStorageUrl;

// Conditional import for download functionality only
import 'pdf_viewer_web.dart'
    if (dart.library.io) 'pdf_viewer_native.dart'
    as platform_viewer;

class PdfViewerWidget extends StatefulWidget {
  final String? pdfUrl;
  final Uint8List? pdfBytes;
  final String title;
  final bool isInvoice;
  final String? downloadFileName;

  /// Shows a "Download Signed PDF" button. Runs the DSC signing flow and
  /// returns the signed PDF, or null if it was cancelled or failed (the
  /// flow has already told the user why). Pass it only where
  /// [DigitalSignatureFlow.isAvailable].
  final Future<Uint8List?> Function(BuildContext context)? onDigitalSign;

  const PdfViewerWidget({
    super.key,
    this.pdfUrl,
    this.pdfBytes,
    required this.title,
    this.isInvoice = false,
    this.downloadFileName,
    this.onDigitalSign,
  }) : assert(
         pdfUrl != null || pdfBytes != null,
         'Either pdfUrl or pdfBytes must be provided',
       );

  @override
  State<PdfViewerWidget> createState() => _PdfViewerWidgetState();
}

class _PdfViewerWidgetState extends State<PdfViewerWidget> {
  final GlobalKey<SfPdfViewerState> _pdfViewerKey = GlobalKey();
  late PdfViewerController _pdfViewerController;
  bool _isLoading = true;
  bool _hasError = false;
  bool _isPrinting = false;
  bool _isDownloading = false;
  bool _isSigning = false;
  String? _errorMessage;
  String? _resolvedUrl;
  String? _blobUrl;

  /// Our stored PDF, downloaded and decrypted (see [_resolveUrl]).
  Uint8List? _fetchedBytes;

  Uint8List? get _bytes => widget.pdfBytes ?? _fetchedBytes;

  @override
  void initState() {
    super.initState();
    _pdfViewerController = PdfViewerController();
    if (widget.pdfBytes != null) {
      if (kIsWeb) {
        _blobUrl = platform_viewer.createBlobUrlFromBytes(widget.pdfBytes!);
      }
    }
    if (widget.pdfBytes == null && widget.pdfUrl != null) {
      _resolveUrl();
    }
  }

  @override
  void didUpdateWidget(PdfViewerWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pdfUrl != widget.pdfUrl ||
        oldWidget.pdfBytes != widget.pdfBytes) {
      _resetState();
      if (widget.pdfBytes != null) {
        if (kIsWeb) {
          _blobUrl = platform_viewer.createBlobUrlFromBytes(widget.pdfBytes!);
        }
      }
      if (widget.pdfBytes == null && widget.pdfUrl != null) {
        _resolveUrl();
      }
    }
  }

  void _resetState() {
    setState(() {
      _isLoading = true;
      _hasError = false;
      _resolvedUrl = null;
      _blobUrl = null;
      _fetchedBytes = null;
      _errorMessage = null;
      _pdfViewerController = PdfViewerController();
    });
  }

  /// Resolves a stored file reference to a URL the viewer can load.
  ///
  /// Files in the private bucket get a short-lived signed URL, since the
  /// browser's PDF frame cannot send an Authorization header.
  Future<void> _resolveUrl() async {
    final String path = widget.pdfUrl?.trim() ?? '';
    if (path.isEmpty) return;
    debugPrint('PdfViewerWidget: Resolving URL for path: $path');

    try {
      // Native local file path fallback
      if (!kIsWeb && !path.startsWith('http') && File(path).existsSync()) {
        if (mounted) setState(() => _resolvedUrl = path);
        return;
      }

      // Our own files are downloaded and decrypted here, then shown from
      // memory: a signed URL would hand the viewer the stored (possibly
      // encrypted) bytes.
      if (SupabaseStorageService.extractObjectKeyFromUrl(path) != null) {
        final bytes = await SupabaseStorageService.readBytes(path);
        if (!mounted) return;
        setState(() {
          _fetchedBytes = bytes;
          if (kIsWeb) {
            _blobUrl = platform_viewer.createBlobUrlFromBytes(bytes);
          }
        });
        return;
      }
      if (mounted) setState(() => _resolvedUrl = path);
    } catch (e) {
      debugPrint('PdfViewerWidget: Failed to resolve URL: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _hasError = true;
          _errorMessage = e.toString();
        });
      }
    }
  }

  /// Returns existing pdfBytes, or downloads them from storage as the
  /// signed-in user.
  Future<Uint8List?> _getPdfBytes() async {
    if (_bytes != null) return _bytes;
    final pdfUrl = widget.pdfUrl;
    if (pdfUrl == null || pdfUrl.trim().isEmpty) return null;

    try {
      // Native local file path — read directly
      if (!kIsWeb && !pdfUrl.startsWith('http') && File(pdfUrl).existsSync()) {
        return await File(pdfUrl).readAsBytes();
      }
      final bytes = await SupabaseStorageService.readBytes(
        resolveStorageUrl(pdfUrl),
      );
      return bytes.isEmpty ? null : bytes;
    } catch (e) {
      debugPrint('PdfViewerWidget: Failed to fetch PDF bytes: $e');
      return null;
    }
  }

  Future<void> _handlePrint() async {
    setState(() => _isPrinting = true);
    try {
      final bytes = await _getPdfBytes();
      if (bytes == null) {
        ToastService.show('PDF bytes not available', type: ToastType.error);
        return;
      }
      final name =
          widget.downloadFileName ??
          '${widget.title.replaceAll(" ", "_").toLowerCase()}.pdf';
      if (kIsWeb || Platform.isMacOS || Platform.isWindows) {
        await platform_viewer.printPdfBytes(bytes);
        return;
      }
      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => bytes,
        name: name,
      );
    } catch (e) {
      ToastService.show('Error triggering print: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  Future<void> _handleDownload() async {
    setState(() => _isDownloading = true);
    try {
      final bytes = await _getPdfBytes();
      if (bytes == null) {
        ToastService.show('PDF bytes not available', type: ToastType.error);
        return;
      }
      final fileName =
          widget.downloadFileName ??
          '${widget.title.replaceAll(" ", "_").toLowerCase()}.pdf';
      final path = await platform_viewer.downloadPdfBytes(bytes, fileName);

      if (kIsWeb) {
        ToastService.show('PDF download started.', type: ToastType.success);
      } else {
        if (path != null) {
          ToastService.show('Downloaded successfully', type: ToastType.success);
        } else {
          ToastService.show('Failed to download PDF', type: ToastType.error);
        }
      }
    } catch (e) {
      ToastService.show('Error downloading PDF: $e', type: ToastType.error);
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  Future<void> _handleSignedDownload() async {
    final sign = widget.onDigitalSign;
    if (sign == null) return;
    setState(() => _isSigning = true);
    try {
      final bytes = await sign(context);
      if (bytes == null || !mounted) return;
      final base =
          widget.downloadFileName ??
          '${widget.title.replaceAll(" ", "_").toLowerCase()}.pdf';
      final stem = base.toLowerCase().endsWith('.pdf')
          ? base.substring(0, base.length - 4)
          : base;
      final path = await platform_viewer.downloadPdfBytes(
        bytes,
        '$stem (Signed).pdf',
      );
      if (!mounted) return;
      if (path == null) {
        await DigitalSignatureFlow.showError(
          context,
          const DscException(
            DscErrorCode.signFailed,
            'The PDF was signed but could not be saved to Downloads.',
          ),
        );
        return;
      }
      await DigitalSignatureFlow.showSaved(context, path);
    } finally {
      if (mounted) setState(() => _isSigning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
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
                  Icon(Icons.picture_as_pdf, color: colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.zoom_out),
                        tooltip: 'Zoom Out',
                        onPressed: () {
                          _pdfViewerController.zoomLevel =
                              (_pdfViewerController.zoomLevel - 0.25).clamp(
                                1.0,
                                5.0,
                              );
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.zoom_in),
                        tooltip: 'Zoom In',
                        onPressed: () {
                          _pdfViewerController.zoomLevel =
                              (_pdfViewerController.zoomLevel + 0.25).clamp(
                                1.0,
                                5.0,
                              );
                        },
                      ),
                      const SizedBox(width: 8),
                      Container(
                        width: 1,
                        height: 24,
                        color: colorScheme.outlineVariant,
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colorScheme.outlineVariant),

            // PDF Content
            Expanded(
              child: Stack(
                children: [
                  _buildPdfViewer(),
                  if (_isLoading)
                    Center(
                      child: CircularProgressIndicator(
                        color: colorScheme.primary,
                      ),
                    ),
                  if (_hasError)
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.error_outline,
                            size: 48,
                            color: colorScheme.error,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Failed to load PDF.',
                            style: textTheme.bodyLarge?.copyWith(
                              color: colorScheme.error,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'The file might be missing or corrupted.',
                            style: textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (_errorMessage != null &&
                              _errorMessage!.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            SizedBox(
                              width: MediaQuery.of(context).size.width * 0.55,
                              child: Text(
                                _errorMessage!,
                                textAlign: TextAlign.center,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          TextButton.icon(
                            onPressed: () {
                              setState(() {
                                _isLoading = true;
                                _hasError = false;
                                _resolvedUrl = null;
                                _errorMessage = null;
                              });
                              if (widget.pdfBytes == null &&
                                  widget.pdfUrl != null) {
                                _resolveUrl();
                              }
                            },
                            icon: const Icon(Icons.refresh),
                            label: const Text('Try Again'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (!_isLoading && !_hasError) ...[
              Divider(height: 1, color: colorScheme.outlineVariant),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (widget.onDigitalSign != null) ...[
                      OutlinedButton.icon(
                        style: ButtonStyle(
                          mouseCursor: WidgetStateProperty.all(
                            SystemMouseCursors.click,
                          ),
                        ),
                        onPressed: _isSigning || _isDownloading
                            ? null
                            : _handleSignedDownload,
                        icon: _isSigning
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.verified_user_rounded),
                        label: const Text('Download Signed PDF'),
                      ),
                      const SizedBox(width: 12),
                    ],
                    FilledButton.icon(
                      style: ButtonStyle(
                        mouseCursor: WidgetStateProperty.all(
                          SystemMouseCursors.click,
                        ),
                      ),
                      onPressed: _isDownloading ? null : _handleDownload,
                      icon: _isDownloading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.download_rounded),
                      label: const Text('Download PDF'),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      style: ButtonStyle(
                        mouseCursor: WidgetStateProperty.all(
                          SystemMouseCursors.click,
                        ),
                      ),
                      onPressed: _isPrinting ? null : _handlePrint,
                      icon: _isPrinting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.print_rounded),
                      label: const Text('Print'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPdfViewer() {
    // Bytes-based PDF (given, or our stored file decrypted)
    final bytes = _bytes;
    if (bytes != null) {
      // On web, use native browser iframe via blob URL
      if (kIsWeb) {
        if (_blobUrl == null) return const SizedBox.shrink();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _isLoading) setState(() => _isLoading = false);
        });
        return platform_viewer.buildWebPdfViewer(_blobUrl!);
      }

      return SfPdfViewer.memory(
        bytes,
        key: _pdfViewerKey,
        controller: _pdfViewerController,
        canShowScrollHead: false,
        pageLayoutMode: PdfPageLayoutMode.continuous,
        onDocumentLoaded: (details) {
          setState(() {
            _isLoading = false;
            _hasError = false;
          });
        },
        onDocumentLoadFailed: (details) {
          setState(() {
            _isLoading = false;
            _hasError = true;
            _errorMessage = details.description;
          });
        },
      );
    }

    // URL-based — wait for resolution
    if (_resolvedUrl == null) {
      return const SizedBox.shrink();
    }

    final url = _resolvedUrl!;

    // On web, always use native iframe viewer
    if (kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isLoading) setState(() => _isLoading = false);
      });
      return platform_viewer.buildWebPdfViewer(url);
    }

    // Native local file path
    if (!url.startsWith('http')) {
      return SfPdfViewer.file(
        File(url),
        key: _pdfViewerKey,
        controller: _pdfViewerController,
        canShowScrollHead: false,
        pageLayoutMode: PdfPageLayoutMode.continuous,
        onDocumentLoaded: (details) {
          setState(() {
            _isLoading = false;
            _hasError = false;
          });
        },
        onDocumentLoadFailed: (details) {
          setState(() {
            _isLoading = false;
            _hasError = true;
            _errorMessage = details.description;
          });
        },
      );
    }

    // Network URL — works on all platforms
    return SfPdfViewer.network(
      url,
      key: _pdfViewerKey,
      controller: _pdfViewerController,
      canShowScrollHead: false,
      pageLayoutMode: PdfPageLayoutMode.continuous,
      onDocumentLoaded: (details) {
        setState(() {
          _isLoading = false;
          _hasError = false;
        });
      },
      onDocumentLoadFailed: (details) {
        setState(() {
          _isLoading = false;
          _hasError = true;
          _errorMessage = details.description;
        });
      },
    );
  }
}

/// Inline PDF preview for a stored file reference.
///
/// Downloads (and decrypts) the file, then shows it from memory; loads
/// again when [url] changes.
class StoragePdfFrame extends StatefulWidget {
  const StoragePdfFrame({super.key, required this.url});

  final String url;

  @override
  State<StoragePdfFrame> createState() => _StoragePdfFrameState();
}

class _StoragePdfFrameState extends State<StoragePdfFrame> {
  late Future<Uint8List> _bytes = _load();
  String? _blobUrl;

  /// Downloaded and decrypted: a signed URL would serve the stored (possibly
  /// encrypted) bytes.
  Future<Uint8List> _load() =>
      SupabaseStorageService.readBytes(resolveStorageUrl(widget.url));

  @override
  void didUpdateWidget(StoragePdfFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _revoke();
      _bytes = _load();
    }
  }

  void _revoke() {
    final url = _blobUrl;
    _blobUrl = null;
    if (url != null) platform_viewer.revokeBlobUrl(url);
  }

  @override
  void dispose() {
    _revoke();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Failed to load PDF preview'));
        }
        final bytes = snapshot.data;
        if (bytes == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (kIsWeb) {
          _blobUrl ??= platform_viewer.createBlobUrlFromBytes(bytes);
          return platform_viewer.buildWebPdfViewer(_blobUrl!);
        }
        return SfPdfViewer.memory(
          bytes,
          canShowScrollHead: false,
          pageLayoutMode: PdfPageLayoutMode.continuous,
        );
      },
    );
  }
}
