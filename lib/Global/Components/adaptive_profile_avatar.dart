import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/image_cache/storage_image_cache.dart';
import '../widgets/file_viewer.dart' show resolveStorageUrl;

/// Profile avatar whose holder background adapts to the photo itself:
/// a **dark** photo gets a light (white) holder and a **light** photo gets a dark
/// holder, so the picture never blends into the surrounding chrome.
/// Also features an Accent border ring in both phone and web.
class AdaptiveProfileAvatar extends StatefulWidget {
  const AdaptiveProfileAvatar({
    super.key,
    required this.imageUrl,
    required this.name,
    required this.radius,
    this.borderWidth = 2.0,
    this.borderColor,
    this.placeholderBackgroundColor,
    this.textStyle,
    this.singleInitial = false,
  });

  /// Show only the first character of [name] in the fallback, not two
  /// initials.
  final bool singleInitial;

  /// Raw or resolved profile-photo URL/path. If `null` or empty, the initials
  /// fallback is shown.
  final String? imageUrl;
  final String name;
  final double radius;
  final double borderWidth;
  final Color? borderColor;
  final Color? placeholderBackgroundColor;
  final TextStyle? textStyle;

  @override
  State<AdaptiveProfileAvatar> createState() => _AdaptiveProfileAvatarState();
}

/// Cache of computed backdrop colors keyed by resolved URL so repeated rebuilds
/// do not decode and resample the photo again.
final Map<String, Color> _adaptiveBackdropCache = <String, Color>{};

class _AdaptiveProfileAvatarState extends State<AdaptiveProfileAvatar> {
  Color? _backdrop;
  Uint8List? _bytes;
  bool _loadFailed = false;

  String? get _resolvedUrl {
    final raw = widget.imageUrl?.trim();
    if (raw == null || raw.isEmpty) return null;
    return resolveStorageUrl(raw);
  }

  @override
  void initState() {
    super.initState();
    // Seed from the caches so a returning page paints the photo and its holder
    // colour on the first frame.
    final String? url = _resolvedUrl;
    if (url != null) {
      _bytes = StorageImageCache.peek(url);
      _backdrop = _adaptiveBackdropCache[url];
    }
    _loadPhoto();
  }

  @override
  void didUpdateWidget(AdaptiveProfileAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      final String? url = _resolvedUrl;
      _bytes = url == null ? null : StorageImageCache.peek(url);
      _backdrop = url == null ? null : _adaptiveBackdropCache[url];
      _loadFailed = false;
      _loadPhoto();
    } else if (_loadFailed) {
      // A parent rebuild is a chance to try again after an earlier failure.
      _loadFailed = false;
      _loadPhoto();
    }
  }

  Future<void> _loadPhoto() async {
    final String? url = _resolvedUrl;
    if (url == null || url.isEmpty) return;

    // Memory, then the persistent cache, then the network: a photo seen once
    // still shows offline and after a restart.
    final Uint8List? bytes = _bytes ?? await StorageImageCache.load(url);
    // The widget may have been disposed or pointed at another photo.
    if (!mounted || url != _resolvedUrl) return;
    if (bytes == null) {
      setState(() => _loadFailed = true);
      return;
    }
    if (_bytes != bytes) setState(() => _bytes = bytes);

    final Color? cached = _adaptiveBackdropCache[url];
    if (cached != null) {
      if (mounted && cached != _backdrop) {
        setState(() => _backdrop = cached);
      }
      return;
    }

    final Color? backdrop = await _computeBackdrop(bytes);
    if (!mounted || backdrop == null || url != _resolvedUrl) return;
    _adaptiveBackdropCache[url] = backdrop;
    setState(() => _backdrop = backdrop);
  }

  /// Averages the photo down to a single colour and flips contrast:
  ///   dark photo  -> white holder
  ///   light photo -> dark holder
  static Future<Color?> _computeBackdrop(Uint8List bytes) async {
    ui.Image? original;
    ui.Image? sampled;
    try {
      original = await _decodeBytes(bytes);
      if (original == null) return null;

      // Downsample through an offscreen canvas to ~24x24 px.
      const int side = 24;
      final ui.PictureRecorder recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(
        original,
        Rect.fromLTWH(
          0,
          0,
          original.width.toDouble(),
          original.height.toDouble(),
        ),
        Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()),
        Paint(),
      );
      sampled = await recorder.endRecording().toImage(side, side);
      original.dispose();
      original = null;

      final ByteData? data = await sampled.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (data == null) return null;

      final Uint8List pixels = data.buffer.asUint8List();
      double r = 0, g = 0, b = 0;
      int opaqueCount = 0;
      for (int i = 0; i + 3 < pixels.length; i += 4) {
        // Skip fully transparent pixels
        if (pixels[i + 3] < 32) continue;
        r += pixels[i];
        g += pixels[i + 1];
        b += pixels[i + 2];
        opaqueCount++;
      }
      if (opaqueCount == 0) return null;

      final Color average = Color.fromARGB(
        255,
        (r / opaqueCount).round(),
        (g / opaqueCount).round(),
        (b / opaqueCount).round(),
      );

      // Perceived brightness decides the contrast-flipped holder colour.
      return average.computeLuminance() < 0.5
          ? Colors.white
          : const Color(0xFF1F1F23);
    } catch (_) {
      return null;
    } finally {
      original?.dispose();
      sampled?.dispose();
    }
  }

  static Future<ui.Image?> _decodeBytes(Uint8List bytes) async {
    try {
      final ui.Codec codec = await ui.instantiateImageCodec(bytes);
      final ui.FrameInfo frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    } catch (_) {
      return null;
    }
  }

  String get _initials {
    final String trimmed = widget.name.trim();
    if (trimmed.isEmpty) return '??';
    if (widget.singleInitial) return trimmed.characters.first.toUpperCase();
    final List<String> parts = trimmed.split(' ');
    if (parts.length >= 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
      return (parts[0][0] + parts[1][0]).toUpperCase();
    }
    return trimmed[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final TextTheme textTheme = theme.textTheme;
    final String? resolvedUrl = _resolvedUrl;
    final bool hasPhoto = resolvedUrl != null && resolvedUrl.isNotEmpty;

    // Holder/backdrop colour: contrast-flipped vs the photo once computed,
    // theme default until then (and for initials fallback).
    final Color holderColor = hasPhoto
        ? (_backdrop ??
              widget.placeholderBackgroundColor ??
              colorScheme.primaryContainer)
        : (widget.placeholderBackgroundColor ?? colorScheme.primaryContainer);

    // Accent border color (#FF852F / colorScheme.tertiary / AppColors.lightAccent)
    final Color borderColor = widget.borderColor ?? colorScheme.tertiary;

    final double borderWidth = widget.borderWidth;
    final double diameter = widget.radius * 2;
    final double innerSize = (diameter - borderWidth * 2).clamp(0.0, diameter);

    final double fontSize = (widget.radius * 0.7).clamp(10.0, 26.0);
    final TextStyle defaultTextStyle =
        textTheme.titleSmall?.copyWith(
          color: colorScheme.onPrimaryContainer,
          fontWeight: FontWeight.bold,
          fontSize: fontSize,
        ) ??
        TextStyle(
          color: colorScheme.onPrimaryContainer,
          fontWeight: FontWeight.bold,
          fontSize: fontSize,
        );

    final TextStyle effectiveTextStyle = widget.textStyle ?? defaultTextStyle;

    final Widget initialsFallback = Center(
      child: Text(_initials, style: effectiveTextStyle),
    );

    final Widget child;
    if (hasPhoto) {
      if (_bytes != null) {
        child = ClipOval(
          child: Image.memory(
            _bytes!,
            width: innerSize,
            height: innerSize,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) => initialsFallback,
          ),
        );
      } else {
        // Blank holder while the photo loads; initials only once it failed.
        child = _loadFailed ? initialsFallback : const SizedBox.shrink();
      }
    } else {
      child = initialsFallback;
    }

    return Container(
      width: diameter,
      height: diameter,
      padding: EdgeInsets.all(borderWidth),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: holderColor,
        shape: BoxShape.circle,
        border: Border.all(color: borderColor, width: borderWidth),
      ),
      child: child,
    );
  }
}
