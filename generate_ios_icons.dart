import 'dart:io';
import 'package:image/image.dart' as img;

void main() {
  // Source image with black background
  final sourceImagePath = 'lib/logo/advok_logo_black_bg.png';
  final iconSetPath = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';

  final bytes = File(sourceImagePath).readAsBytesSync();
  final sourceImage = img.decodeImage(bytes);

  if (sourceImage == null) {
    stderr.writeln('Could not decode source image');
    return;
  }

  // Define all required icon sizes
  final icons = [
    {'filename': 'Icon-App-20x20@1x.png', 'size': 20},
    {'filename': 'Icon-App-20x20@2x.png', 'size': 40},
    {'filename': 'Icon-App-20x20@3x.png', 'size': 60},
    {'filename': 'Icon-App-29x29@1x.png', 'size': 29},
    {'filename': 'Icon-App-29x29@2x.png', 'size': 58},
    {'filename': 'Icon-App-29x29@3x.png', 'size': 87},
    {'filename': 'Icon-App-40x40@1x.png', 'size': 40},
    {'filename': 'Icon-App-40x40@2x.png', 'size': 80},
    {'filename': 'Icon-App-40x40@3x.png', 'size': 120},
    {'filename': 'Icon-App-50x50@1x.png', 'size': 50},
    {'filename': 'Icon-App-50x50@2x.png', 'size': 100},
    {'filename': 'Icon-App-57x57@1x.png', 'size': 57},
    {'filename': 'Icon-App-57x57@2x.png', 'size': 114},
    {'filename': 'Icon-App-60x60@2x.png', 'size': 120},
    {'filename': 'Icon-App-60x60@3x.png', 'size': 180},
    {'filename': 'Icon-App-72x72@1x.png', 'size': 72},
    {'filename': 'Icon-App-72x72@2x.png', 'size': 144},
    {'filename': 'Icon-App-76x76@1x.png', 'size': 76},
    {'filename': 'Icon-App-76x76@2x.png', 'size': 152},
    {'filename': 'Icon-App-83.5x83.5@2x.png', 'size': 167},
    {'filename': 'Icon-App-1024x1024@1x.png', 'size': 1024},
  ];

  // Create icon set directory if it doesn't exist
  Directory(iconSetPath).createSync(recursive: true);

  for (final icon in icons) {
    final size = icon['size'] as int;
    final filename = icon['filename'] as String;

    // Resize the image
    final resized = img.copyResize(
      sourceImage,
      width: size,
      height: size,
      interpolation: img.Interpolation.cubic,
    );

    // Save the icon
    final outputPath = '$iconSetPath/$filename';
    File(outputPath).writeAsBytesSync(img.encodePng(resized));
    stdout.writeln('Generated: $outputPath (${size}x$size)');
  }

  stdout.writeln('\n✓ All iOS app icons generated with black background!');
}
