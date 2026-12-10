import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import '../../toast/toast_service.dart';

/// Largest file (in bytes) an uploaded image may be once it has been cropped.
const int kMaxUploadImageBytes = 800 * 1024;

/// Shape of the crop frame drawn over the image.
enum CropFrameShape { circle, roundedRect, rect }

/// Encoding of the cropped result.
enum CroppedImageFormat { jpeg, png }

/// The frame an image is cropped to: its aspect ratio, how it is drawn and
/// how the result is encoded. Use one of the presets so the same kind of
/// image is always cropped the same way across the app.
class ImageCropPreset {
  const ImageCropPreset({
    required this.aspectRatio,
    this.shape = CropFrameShape.roundedRect,
    this.outputWidth = 800,
    this.format = CroppedImageFormat.jpeg,
    this.allowFit = false,
    this.circleGuide = false,
    this.title = 'Crop image',
  });

  /// Width / height of the frame and of the cropped image.
  final double aspectRatio;
  final CropFrameShape shape;

  /// Width in pixels of the result. Smaller when the picked image does not
  /// have that many pixels inside the frame (it is never upscaled past them).
  final int outputWidth;

  /// JPEG for photos; PNG keeps transparency and sharp edges (logos, QR).
  final CroppedImageFormat format;

  /// Lets the user zoom out until the whole image fits inside the frame. The
  /// space around it is transparent (PNG) or white (JPEG). Off for photos,
  /// which must always fill the frame.
  final bool allowFit;

  /// Draws a faint circle inside a square frame, for images that are shown
  /// both as a circle and as a square (the firm logo).
  final bool circleGuide;

  /// Dialog title.
  final String title;

  /// File extension (no dot) of images cropped with this preset.
  String get fileExtension => format == CroppedImageFormat.png ? 'png' : 'jpg';

  /// Profile / employee photo: square image shown as a circle.
  static const profilePhoto = ImageCropPreset(
    aspectRatio: 1,
    shape: CropFrameShape.circle,
    outputWidth: 512,
    title: 'Crop profile photo',
  );

  /// Firm logo: square with rounded corners on invoices, a circle in the app.
  static const firmLogo = ImageCropPreset(
    aspectRatio: 1,
    shape: CropFrameShape.roundedRect,
    outputWidth: 600,
    format: CroppedImageFormat.png,
    allowFit: true,
    circleGuide: true,
    title: 'Crop firm logo',
  );

  /// Logo printed on the invoice header (square, rounded corners).
  static const invoiceLogo = ImageCropPreset(
    aspectRatio: 1,
    shape: CropFrameShape.roundedRect,
    outputWidth: 600,
    format: CroppedImageFormat.png,
    allowFit: true,
    title: 'Crop invoice logo',
  );

  /// Signature printed on the invoice: the 140 × 45 signature box.
  static const signature = ImageCropPreset(
    aspectRatio: 140 / 45,
    shape: CropFrameShape.rect,
    outputWidth: 840,
    format: CroppedImageFormat.png,
    allowFit: true,
    title: 'Crop signature',
  );

  /// Payment QR code: square, kept sharp.
  static const paymentQr = ImageCropPreset(
    aspectRatio: 1,
    shape: CropFrameShape.rect,
    outputWidth: 600,
    format: CroppedImageFormat.png,
    allowFit: true,
    title: 'Crop payment QR',
  );
}

/// A cropped image ready to upload.
class CroppedImage {
  const CroppedImage(this.bytes, this.format);

  final Uint8List bytes;
  final CroppedImageFormat format;

  /// File extension without the dot: `jpg` or `png`.
  String get extension => format == CroppedImageFormat.png ? 'png' : 'jpg';

  String get contentType =>
      format == CroppedImageFormat.png ? 'image/png' : 'image/jpeg';
}

/// Shows the crop dialog for [imageBytes]. Returns the cropped image, or null
/// when the user cancels or the image cannot be read.
Future<CroppedImage?> showImageCropDialog(
  BuildContext context, {
  required Uint8List imageBytes,
  required ImageCropPreset preset,
  String? title,
  int maxBytes = kMaxUploadImageBytes,
}) {
  return showDialog<CroppedImage>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    builder: (_) => ImageCropDialog(
      imageBytes: imageBytes,
      preset: preset,
      title: title,
      maxBytes: maxBytes,
    ),
  );
}

class ImageCropDialog extends StatefulWidget {
  const ImageCropDialog({
    super.key,
    required this.imageBytes,
    required this.preset,
    this.title,
    this.maxBytes = kMaxUploadImageBytes,
  });

  final Uint8List imageBytes;
  final ImageCropPreset preset;
  final String? title;
  final int maxBytes;

  @override
  State<ImageCropDialog> createState() => _ImageCropDialogState();
}

class _ImageCropDialogState extends State<ImageCropDialog> {
  /// Longest side the picked image is decoded at; plenty for any frame.
  static const int _maxDecodeSide = 4096;
  static const double _framePadding = 28;

  /// How far past "fills the frame" the user can zoom in.
  static const double _maxZoom = 6;

  ui.Image? _image;
  bool _saving = false;

  int _quarterTurns = 0;

  /// Display pixels per image pixel. Null until the first layout.
  double? _scale;

  /// Image centre minus frame centre, in display pixels.
  Offset _offset = Offset.zero;

  /// Frame size of the last layout; the state above is relative to it.
  Size? _frameSize;

  bool _interacting = false;
  double _gestureStartScale = 1;
  Offset _gestureStartOffset = Offset.zero;
  Offset _gestureStartFocal = Offset.zero;

  ImageCropPreset get _preset => widget.preset;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  Future<void> _decode() async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(widget.imageBytes);
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (w, h) {
          final longest = math.max(w, h);
          if (longest <= _maxDecodeSide) return ui.TargetImageSize();
          return w >= h
              ? ui.TargetImageSize(width: _maxDecodeSide)
              : ui.TargetImageSize(height: _maxDecodeSide);
        },
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
    } catch (e) {
      debugPrint('ImageCropDialog: could not decode image: $e');
      if (!mounted) return;
      ToastService.show(
        'This image could not be opened. Please choose another one.',
        type: ToastType.error,
      );
      Navigator.of(context).pop();
    }
  }

  // ── Geometry ──────────────────────────────────────────────────────────────

  Size get _rotatedImageSize {
    final image = _image!;
    final w = image.width.toDouble(), h = image.height.toDouble();
    return _quarterTurns.isOdd ? Size(h, w) : Size(w, h);
  }

  Size _frameFor(Size viewport) {
    final availW = math.max(1.0, viewport.width - _framePadding * 2);
    final availH = math.max(1.0, viewport.height - _framePadding * 2);
    var w = availW;
    var h = w / _preset.aspectRatio;
    if (h > availH) {
      h = availH;
      w = h * _preset.aspectRatio;
    }
    return Size(w, h);
  }

  double _coverScale(Size frame) {
    final s = _rotatedImageSize;
    return math.max(frame.width / s.width, frame.height / s.height);
  }

  double _fitScale(Size frame) {
    final s = _rotatedImageSize;
    return math.min(frame.width / s.width, frame.height / s.height);
  }

  double _minScale(Size frame) =>
      _preset.allowFit ? _fitScale(frame) : _coverScale(frame);

  double _maxScale(Size frame) => _coverScale(frame) * _maxZoom;

  double _initialScale(Size frame) =>
      _preset.allowFit ? _fitScale(frame) : _coverScale(frame);

  /// Keeps the frame covered by the image on axes where the image is larger,
  /// and the image inside the frame on axes where it is smaller.
  Offset _clampOffset(Offset o, double scale, Size frame) {
    final s = _rotatedImageSize * scale;
    final mx = (s.width - frame.width).abs() / 2;
    final my = (s.height - frame.height).abs() / 2;
    return Offset(o.dx.clamp(-mx, mx), o.dy.clamp(-my, my));
  }

  /// Brings the state in line with [frame] (first layout, window resize).
  void _syncToFrame(Size frame) {
    if (_scale == null || _frameSize == null) {
      _scale = _initialScale(frame);
      _offset = Offset.zero;
    } else if (_frameSize != frame) {
      final factor = frame.width / _frameSize!.width;
      _scale = _scale! * factor;
      _offset = _offset * factor;
    }
    _frameSize = frame;
    _scale = _scale!.clamp(_minScale(frame), _maxScale(frame));
    _offset = _clampOffset(_offset, _scale!, frame);
  }

  /// Zooms to [newScale] keeping the image point under [focal] (relative to
  /// the frame centre) where it is.
  void _zoomTo(double newScale, {Offset focal = Offset.zero}) {
    final frame = _frameSize;
    final scale = _scale;
    if (frame == null || scale == null) return;
    final clamped = newScale.clamp(_minScale(frame), _maxScale(frame));
    final ratio = clamped / scale;
    setState(() {
      _scale = clamped;
      _offset = _clampOffset(focal - (focal - _offset) * ratio, clamped, frame);
    });
  }

  double get _sliderValue {
    final frame = _frameSize, scale = _scale;
    if (frame == null || scale == null) return 0;
    final min = _minScale(frame), max = _maxScale(frame);
    if (max <= min) return 0;
    return (math.log(scale / min) / math.log(max / min)).clamp(0.0, 1.0);
  }

  void _onSliderChanged(double t) {
    final frame = _frameSize;
    if (frame == null) return;
    final min = _minScale(frame), max = _maxScale(frame);
    _zoomTo(min * math.pow(max / min, t));
  }

  void _zoomBy(double factor) {
    final scale = _scale;
    if (scale != null) _zoomTo(scale * factor);
  }

  void _rotate() {
    final frame = _frameSize;
    setState(() {
      _quarterTurns = (_quarterTurns + 1) % 4;
      if (frame != null) {
        _scale = _initialScale(frame);
        _offset = Offset.zero;
      }
    });
  }

  void _reset() {
    final frame = _frameSize;
    setState(() {
      _quarterTurns = 0;
      if (frame != null) {
        _scale = _initialScale(frame);
        _offset = Offset.zero;
      }
    });
  }

  // ── Gestures ──────────────────────────────────────────────────────────────

  void _onScaleStart(ScaleStartDetails d, Offset centre) {
    if (_scale == null) return;
    _gestureStartScale = _scale!;
    _gestureStartOffset = _offset;
    _gestureStartFocal = d.localFocalPoint - centre;
    setState(() => _interacting = true);
  }

  void _onScaleUpdate(ScaleUpdateDetails d, Offset centre) {
    final frame = _frameSize;
    if (frame == null || _scale == null) return;
    final newScale = (_gestureStartScale * d.scale).clamp(
      _minScale(frame),
      _maxScale(frame),
    );
    final ratio = newScale / _gestureStartScale;
    final focal = d.localFocalPoint - centre;
    final newOffset =
        focal - (_gestureStartFocal - _gestureStartOffset) * ratio;
    setState(() {
      _scale = newScale;
      _offset = _clampOffset(newOffset, newScale, frame);
    });
  }

  void _onScaleEnd(ScaleEndDetails _) {
    if (_interacting) setState(() => _interacting = false);
  }

  void _onPointerSignal(PointerSignalEvent event, Offset centre) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      final scroll = e as PointerScrollEvent;
      final scale = _scale;
      if (scale == null) return;
      final factor = math.exp(-scroll.scrollDelta.dy / 400);
      _zoomTo(scale * factor, focal: scroll.localPosition - centre);
    });
  }

  // ── Output ────────────────────────────────────────────────────────────────

  Future<void> _apply() async {
    if (_saving || _image == null || _frameSize == null || _scale == null) {
      return;
    }
    setState(() => _saving = true);
    // Let the button show its spinner before the encode runs.
    await Future<void>.delayed(const Duration(milliseconds: 16));
    try {
      final frame = _frameSize!;
      // Image pixels across the frame: the most detail the crop can hold.
      final sourceWidth = frame.width / _scale!;
      final minWidth = math.min(256, _preset.outputWidth);
      var width = sourceWidth
          .round()
          .clamp(minWidth, _preset.outputWidth)
          .toInt();

      CroppedImage? result;
      for (var attempt = 0; attempt < 5; attempt++) {
        final cropped = await _render(width);
        if (cropped.bytes.lengthInBytes <= widget.maxBytes) {
          result = cropped;
          break;
        }
        width = (width * 0.75).round();
        if (width < 64) break;
      }
      if (!mounted) return;
      if (result == null) {
        setState(() => _saving = false);
        ToastService.show(
          'Image size must not exceed ${widget.maxBytes ~/ 1024} KB.',
          type: ToastType.error,
        );
        return;
      }
      Navigator.of(context).pop(result);
    } catch (e) {
      debugPrint('ImageCropDialog: crop failed: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      ToastService.show(
        'Could not crop the image. Please try again.',
        type: ToastType.error,
      );
    }
  }

  /// Draws exactly what is inside the frame at [width] pixels wide.
  Future<CroppedImage> _render(int width) async {
    final image = _image!;
    final frame = _frameSize!;
    final height = math.max(1, (width / _preset.aspectRatio).round());
    final png = _preset.format == CroppedImageFormat.png;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    if (!png) {
      canvas.drawRect(
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..color = Colors.white,
      );
    }
    canvas.scale(width / frame.width, height / frame.height);
    _paintImage(
      canvas,
      image,
      centre: Offset(frame.width / 2, frame.height / 2) + _offset,
      scale: _scale!,
      quarterTurns: _quarterTurns,
    );
    final picture = recorder.endRecording();
    final output = await picture.toImage(width, height);
    picture.dispose();

    try {
      if (png) {
        final data = await output.toByteData(format: ui.ImageByteFormat.png);
        return CroppedImage(data!.buffer.asUint8List(), CroppedImageFormat.png);
      }
      final data = await output.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      final job = (
        rgba: data!.buffer.asUint8List(),
        width: width,
        height: height,
      );
      final jpg = kIsWeb ? _encodeJpeg(job) : await compute(_encodeJpeg, job);
      return CroppedImage(jpg, CroppedImageFormat.jpeg);
    } finally {
      output.dispose();
    }
  }

  // ── UI ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final media = MediaQuery.of(context);
    final isCompact = media.size.width < 600;
    final viewportHeight = (media.size.height * (isCompact ? 0.48 : 0.5)).clamp(
      240.0,
      440.0,
    );

    return PopScope(
      canPop: !_saving,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: colorScheme.surface,
        elevation: 0,
        insetPadding: EdgeInsets.symmetric(
          horizontal: isCompact ? 12 : 40,
          vertical: 24,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(colorScheme, textTheme),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    height: viewportHeight,
                    child: _image == null
                        ? ColoredBox(
                            color: const Color(0xFF111318),
                            child: Center(
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: colorScheme.primary,
                              ),
                            ),
                          )
                        : _buildViewport(),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  _preset.allowFit
                      ? 'Drag to move · pinch, scroll or use the slider to zoom. '
                            'Zoom out to fit the whole image.'
                      : 'Drag to move · pinch, scroll or use the slider to zoom.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(height: 8),
                _buildControls(colorScheme, textTheme),
                const SizedBox(height: 16),
                _buildActions(colorScheme, textTheme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ColorScheme colorScheme, TextTheme textTheme) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(Icons.crop_rounded, color: colorScheme.primary, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            widget.title ?? _preset.title,
            style: textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        IconButton(
          tooltip: 'Cancel',
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          icon: Icon(
            Icons.close_rounded,
            color: colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
      ],
    );
  }

  Widget _buildViewport() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final centre = viewport.center(Offset.zero);
        final frame = _frameFor(viewport);
        _syncToFrame(frame);

        return MouseRegion(
          cursor: _interacting
              ? SystemMouseCursors.grabbing
              : SystemMouseCursors.grab,
          child: Listener(
            onPointerSignal: (e) => _onPointerSignal(e, centre),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: (d) => _onScaleStart(d, centre),
              onScaleUpdate: (d) => _onScaleUpdate(d, centre),
              onScaleEnd: _onScaleEnd,
              onDoubleTap: () => _zoomBy(_sliderValue > 0.5 ? 0.5 : 2),
              child: CustomPaint(
                size: viewport,
                painter: _CropPainter(
                  image: _image!,
                  scale: _scale!,
                  offset: _offset,
                  quarterTurns: _quarterTurns,
                  frame: Rect.fromCenter(
                    center: centre,
                    width: frame.width,
                    height: frame.height,
                  ),
                  shape: _preset.shape,
                  transparentBackdrop: _preset.format == CroppedImageFormat.png,
                  showGrid: _interacting,
                  circleGuide: _preset.circleGuide,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildControls(ColorScheme colorScheme, TextTheme textTheme) {
    final enabled = _image != null && !_saving;
    final iconColor = colorScheme.onSurface.withValues(alpha: 0.75);
    return Row(
      children: [
        IconButton(
          tooltip: 'Zoom out',
          onPressed: enabled ? () => _zoomBy(1 / 1.25) : null,
          icon: Icon(Icons.zoom_out_rounded, color: iconColor),
        ),
        Expanded(
          child: Slider(
            value: _sliderValue,
            onChanged: enabled ? _onSliderChanged : null,
            onChangeStart: (_) => setState(() => _interacting = true),
            onChangeEnd: (_) => setState(() => _interacting = false),
          ),
        ),
        IconButton(
          tooltip: 'Zoom in',
          onPressed: enabled ? () => _zoomBy(1.25) : null,
          icon: Icon(Icons.zoom_in_rounded, color: iconColor),
        ),
        Container(
          width: 1,
          height: 24,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          color: colorScheme.outline.withValues(alpha: 0.3),
        ),
        IconButton(
          tooltip: 'Rotate',
          onPressed: enabled ? _rotate : null,
          icon: Icon(Icons.rotate_90_degrees_cw_rounded, color: iconColor),
        ),
        IconButton(
          tooltip: 'Reset',
          onPressed: enabled ? _reset : null,
          icon: Icon(Icons.restart_alt_rounded, color: iconColor),
        ),
      ],
    );
  }

  Widget _buildActions(ColorScheme colorScheme, TextTheme textTheme) {
    return Row(
      children: [
        Expanded(
          child: TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: colorScheme.outline.withValues(alpha: 0.3),
                ),
              ),
            ),
            child: Text(
              'Cancel',
              style: textTheme.titleMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.7),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: ElevatedButton(
            onPressed: _image == null || _saving ? null : _apply,
            style: ElevatedButton.styleFrom(
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              padding: const EdgeInsets.symmetric(vertical: 16),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: _saving
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colorScheme.onPrimary,
                    ),
                  )
                : Text(
                    'Apply',
                    style: textTheme.titleMedium?.copyWith(
                      color: colorScheme.onPrimary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

/// Draws [image] centred on [centre], rotated by [quarterTurns] and scaled by
/// [scale]. Shared by the on-screen preview and the cropped output so the
/// result is exactly what the user saw inside the frame.
void _paintImage(
  Canvas canvas,
  ui.Image image, {
  required Offset centre,
  required double scale,
  required int quarterTurns,
}) {
  canvas
    ..save()
    ..translate(centre.dx, centre.dy)
    ..rotate(quarterTurns * math.pi / 2)
    ..scale(scale);
  canvas.drawImage(
    image,
    Offset(-image.width / 2, -image.height / 2),
    Paint()
      ..filterQuality = FilterQuality.medium
      ..isAntiAlias = true,
  );
  canvas.restore();
}

Uint8List _encodeJpeg(({Uint8List rgba, int width, int height}) job) {
  final image = img.Image.fromBytes(
    width: job.width,
    height: job.height,
    bytes: job.rgba.buffer,
    bytesOffset: job.rgba.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  );
  return img.encodeJpg(image, quality: 88);
}

class _CropPainter extends CustomPainter {
  _CropPainter({
    required this.image,
    required this.scale,
    required this.offset,
    required this.quarterTurns,
    required this.frame,
    required this.shape,
    required this.transparentBackdrop,
    required this.showGrid,
    required this.circleGuide,
  });

  final ui.Image image;
  final double scale;
  final Offset offset;
  final int quarterTurns;
  final Rect frame;
  final CropFrameShape shape;
  final bool transparentBackdrop;
  final bool showGrid;
  final bool circleGuide;

  Path _framePath() {
    switch (shape) {
      case CropFrameShape.circle:
        return Path()..addOval(frame);
      case CropFrameShape.roundedRect:
        final r = frame.shortestSide * 0.08;
        return Path()
          ..addRRect(RRect.fromRectAndRadius(frame, Radius.circular(r)));
      case CropFrameShape.rect:
        return Path()..addRect(frame);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;

    // Backdrop: a checkerboard shows transparency for PNG crops (and keeps
    // dark ink on a transparent signature visible); photos get a dark stage.
    if (transparentBackdrop) {
      canvas.drawRect(bounds, Paint()..color = const Color(0xFFFFFFFF));
      final cell = Paint()..color = const Color(0xFFE5E7EB);
      const s = 12.0;
      for (var y = 0; y * s < size.height; y++) {
        for (var x = 0; x * s < size.width; x++) {
          if ((x + y).isOdd) {
            canvas.drawRect(Rect.fromLTWH(x * s, y * s, s, s), cell);
          }
        }
      }
    } else {
      canvas.drawRect(bounds, Paint()..color = const Color(0xFF111318));
    }

    _paintImage(
      canvas,
      image,
      centre: frame.center + offset,
      scale: scale,
      quarterTurns: quarterTurns,
    );

    // Dim everything outside the frame.
    final framePath = _framePath();
    final outside = Path.combine(
      PathOperation.difference,
      Path()..addRect(bounds),
      framePath,
    );
    canvas.drawPath(
      outside,
      Paint()..color = Colors.black.withValues(alpha: 0.62),
    );

    if (showGrid) {
      canvas.save();
      canvas.clipPath(framePath);
      final grid = Paint()
        ..color = Colors.white.withValues(alpha: 0.5)
        ..strokeWidth = 1;
      for (var i = 1; i < 3; i++) {
        final x = frame.left + frame.width * i / 3;
        final y = frame.top + frame.height * i / 3;
        canvas.drawLine(Offset(x, frame.top), Offset(x, frame.bottom), grid);
        canvas.drawLine(Offset(frame.left, y), Offset(frame.right, y), grid);
      }
      canvas.restore();
    }

    if (circleGuide && shape != CropFrameShape.circle) {
      canvas.drawOval(
        frame.deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white.withValues(alpha: 0.55),
      );
    }

    canvas.drawPath(
      framePath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      old.image != image ||
      old.scale != scale ||
      old.offset != offset ||
      old.quarterTurns != quarterTurns ||
      old.frame != frame ||
      old.shape != shape ||
      old.transparentBackdrop != transparentBackdrop ||
      old.showGrid != showGrid ||
      old.circleGuide != circleGuide;
}
