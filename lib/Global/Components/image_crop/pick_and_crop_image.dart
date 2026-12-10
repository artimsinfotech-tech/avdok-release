import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../toast/toast_service.dart';
import 'image_crop_dialog.dart';

export 'image_crop_dialog.dart'
    show
        CroppedImage,
        CroppedImageFormat,
        ImageCropPreset,
        kMaxUploadImageBytes,
        showImageCropDialog;

/// Largest picked file accepted before cropping (the crop itself is then
/// downscaled and must fit [kMaxUploadImageBytes]).
const int _maxSourceBytes = 25 * 1024 * 1024;

/// Picks an image from the gallery and opens the crop dialog with [preset]'s
/// frame, so the uploaded image is exactly the part the user framed.
///
/// Handles the gallery permission on Android / iOS. Returns null when the
/// user cancels, denies permission, or the image cannot be used (a toast
/// explains why).
Future<CroppedImage?> pickAndCropImage(
  BuildContext context, {
  required ImageCropPreset preset,
  String? title,
  int maxBytes = kMaxUploadImageBytes,
}) async {
  try {
    if (!await _ensureGalleryPermission(context)) return null;

    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      // Bounds the decode on mobile / web; far more than any crop needs.
      maxWidth: 2400,
      maxHeight: 2400,
    );
    if (picked == null) return null;

    final bytes = await picked.readAsBytes();
    if (bytes.lengthInBytes > _maxSourceBytes) {
      ToastService.show(
        'This image is too large. Please choose one under 25 MB.',
        type: ToastType.error,
      );
      return null;
    }

    if (!context.mounted) return null;
    return await showImageCropDialog(
      context,
      imageBytes: bytes,
      preset: preset,
      title: title,
      maxBytes: maxBytes,
    );
  } catch (e) {
    debugPrint('pickAndCropImage failed: $e');
    ToastService.show(
      'Could not open the image. Please try again.',
      type: ToastType.error,
    );
    return null;
  }
}

/// Web and desktop pickers need no permission. On Android / iOS asks for
/// photo access and, when it was permanently denied, offers the settings.
Future<bool> _ensureGalleryPermission(BuildContext context) async {
  if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return true;

  PermissionStatus status;
  if (Platform.isAndroid) {
    final androidInfo = await DeviceInfoPlugin().androidInfo;
    status = androidInfo.version.sdkInt <= 32
        ? await Permission.storage.request()
        : await Permission.photos.request();
  } else {
    status = await Permission.photos.request();
  }
  if (status.isGranted || status.isLimited) return true;

  final permanentlyDenied =
      await Permission.photos.isPermanentlyDenied ||
      await Permission.storage.isPermanentlyDenied;
  if (permanentlyDenied && context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Permission Required'),
        content: const Text(
          'Gallery access is needed to select an image. Please enable it in the app settings.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              openAppSettings();
            },
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
  } else {
    ToastService.show('Gallery permission denied.', type: ToastType.error);
  }
  return false;
}
