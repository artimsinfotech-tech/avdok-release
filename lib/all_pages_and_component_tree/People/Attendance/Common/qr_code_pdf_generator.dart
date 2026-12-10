import '../../../../services/image_cache/storage_image_cache.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:permission_handler/permission_handler.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../Global/functions/save_file.dart' show saveFileBytes;
import '../../../../Global/widgets/file_viewer.dart' show resolveStorageUrl;
import '../../../../services/globals.dart';

/// Generates and downloads a styled A4 portrait PDF with the attendance QR code.
/// Returns the saved file path, or null on failure.
Future<String?> downloadAttendanceQrPdf() async {
  final qrData = Globals.firmDetails?.id ?? '';
  final firmName = Globals.firmDetails?.firmName ?? 'Your Firm';
  final logoUrl = Globals.firmDetails?.firmLogo;
  final parts = [
    Globals.firmDetails?.landmark,
    Globals.firmDetails?.city,
    Globals.firmDetails?.state,
  ].where((s) => s != null && s.isNotEmpty).join(', ');
  final firmAddress = parts.isNotEmpty ? parts : null;

  final qrBytes = await _renderQrToBytes(qrData);

  pw.MemoryImage? logoImage;
  if (logoUrl != null && logoUrl.isNotEmpty) {
    logoImage = await _fetchImage(logoUrl);
  }

  final avdokLogoBytes = await rootBundle.load('lib/logo/Avdok_light_mode.png');
  final avdokLogo = pw.MemoryImage(avdokLogoBytes.buffer.asUint8List());

  final pdfBytes = await _buildPdf(
    qrBytes: qrBytes,
    firmName: firmName,
    firmAddress: firmAddress,
    logoImage: logoImage,
    avdokLogo: avdokLogo,
  );

  return _savePdf(pdfBytes, 'attendance_qr_${firmName.replaceAll(' ', '_')}.pdf');
}

Future<Uint8List> _renderQrToBytes(String data) async {
  final painter = QrPainter(
    data: data.isEmpty ? 'avdok_attendance' : data,
    version: QrVersions.auto,
    gapless: true,
    // ignore: deprecated_member_use
    color: const ui.Color(0xFF1C1C1C),
    // ignore: deprecated_member_use
    emptyColor: const ui.Color(0xFFFFFFFF),
  );
  final imageData = await painter.toImageData(900);
  return imageData!.buffer.asUint8List();
}

Future<pw.MemoryImage?> _fetchImage(String url) async {
  try {
    // Through the image cache: decrypted, and available offline.
    final bytes = await StorageImageCache.load(
      resolveStorageUrl(url),
    ).timeout(const Duration(seconds: 5));
    if (bytes != null && bytes.isNotEmpty) return pw.MemoryImage(bytes);
  } catch (_) {}
  return null;
}

Future<Uint8List> _buildPdf({
  required Uint8List qrBytes,
  required String firmName,
  String? firmAddress,
  pw.MemoryImage? logoImage,
  required pw.MemoryImage avdokLogo,
}) async {
  final doc = pw.Document();

  // Theme: tertiary = #FF852F (orange)
  const tertiary = PdfColor.fromInt(0xFFFF852F);
  const tertiaryDark = PdfColor.fromInt(0xFFCC6A24);
  const onTertiary = PdfColors.white;
  const darkText = PdfColor.fromInt(0xFF1C1C1E);
  const mutedText = PdfColor.fromInt(0xFF6B7280);
  const borderColor = PdfColor.fromInt(0xFFE5E7EB);
  const bgColor = PdfColor.fromInt(0xFFFAFAFA);
  const white = PdfColors.white;

  final qrImage = pw.MemoryImage(qrBytes);

  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: pw.EdgeInsets.zero,
      build: (ctx) => pw.Stack(
        children: [
          // ── Page background ──────────────────────────────────────────
          pw.Container(width: double.infinity, height: double.infinity, color: bgColor),

          // ── Top header band ──────────────────────────────────────────
          pw.Positioned(
            top: 0, left: 0, right: 0,
            child: pw.Container(
              height: 88,
              decoration: const pw.BoxDecoration(
                gradient: pw.LinearGradient(
                  colors: [tertiary, tertiaryDark],
                  begin: pw.Alignment.centerLeft,
                  end: pw.Alignment.centerRight,
                ),
              ),
            ),
          ),

          // ── Bottom footer band ────────────────────────────────────────
          pw.Positioned(
            bottom: 0, left: 0, right: 0,
            child: pw.Container(height: 6, color: tertiary),
          ),

          // ── Content ──────────────────────────────────────────────────
          pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(52, 0, 52, 36),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [

                // ── Header row (inside band) ──────────────────────────
                pw.SizedBox(height: 16),
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    // Logo (only if firm has one)
                    if (logoImage != null) ...[
                      pw.Container(
                        width: 56,
                        height: 56,
                        decoration: pw.BoxDecoration(
                          color: white,
                          borderRadius: pw.BorderRadius.circular(10),
                          border: pw.Border.all(
                            color: PdfColor.fromInt(0x33FFFFFF),
                            width: 1.5,
                          ),
                        ),
                        padding: const pw.EdgeInsets.all(1.5),
                        child: pw.ClipRRect(
                          horizontalRadius: 8,
                          verticalRadius: 8,
                          child: pw.Image(
                            logoImage,
                            width: 53,
                            height: 53,
                            fit: pw.BoxFit.cover,
                          ),
                        ),
                      ),
                      pw.SizedBox(width: 16),
                    ],
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            firmName,
                            style: pw.TextStyle(
                              fontSize: 20,
                              fontWeight: pw.FontWeight.bold,
                              color: onTertiary,
                            ),
                          ),
                          if (firmAddress != null) ...[
                            pw.SizedBox(height: 3),
                            pw.Text(
                              firmAddress,
                              style: pw.TextStyle(
                                fontSize: 10,
                                color: PdfColor.fromInt(0xFFFFE0C0),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),

                pw.SizedBox(height: 52),

                // ── Official label (above section title) ─────────────
                pw.Text(
                  'Official Attendance QR Code',
                  style: pw.TextStyle(
                    fontSize: 14,
                    fontWeight: pw.FontWeight.bold,
                    color: darkText,
                  ),
                ),
                pw.SizedBox(height: 10),

                // ── Section title ────────────────────────────────────
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFFFFF3E8),
                    borderRadius: pw.BorderRadius.circular(10),
                    border: pw.Border.all(color: PdfColor.fromInt(0xFFFFCC99)),
                  ),
                  child: pw.Text(
                    'SCAN TO MARK ATTENDANCE',
                    style: pw.TextStyle(
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                      color: tertiaryDark,
                      letterSpacing: 1.5,
                    ),
                  ),
                ),

                pw.SizedBox(height: 8),
                pw.Text(
                  'Present this QR code to employees for daily attendance verification',
                  style: pw.TextStyle(fontSize: 10, color: mutedText),
                  textAlign: pw.TextAlign.center,
                ),

                pw.SizedBox(height: 30),

                // ── QR Card ──────────────────────────────────────────
                pw.Container(
                  width: 350,
                  decoration: pw.BoxDecoration(
                    color: white,
                    borderRadius: pw.BorderRadius.circular(20),
                    border: pw.Border.all(color: borderColor, width: 1.5),
                  ),
                  padding: const pw.EdgeInsets.all(20),
                  child: pw.Column(
                    children: [
                      // QR header label
                      pw.Row(
                        mainAxisAlignment: pw.MainAxisAlignment.center,
                        children: [
                          pw.Container(
                            width: 6, height: 6,
                            decoration: pw.BoxDecoration(
                              color: tertiary,
                              borderRadius: pw.BorderRadius.circular(3),
                            ),
                          ),
                          pw.SizedBox(width: 6),
                          pw.Text(
                            'Attendance QR Code',
                            style: pw.TextStyle(
                              fontSize: 11,
                              fontWeight: pw.FontWeight.bold,
                              color: darkText,
                            ),
                          ),
                          pw.SizedBox(width: 6),
                          pw.Container(
                            width: 6, height: 6,
                            decoration: pw.BoxDecoration(
                              color: tertiary,
                              borderRadius: pw.BorderRadius.circular(3),
                            ),
                          ),
                        ],
                      ),
                      pw.SizedBox(height: 16),

                      // QR with logo overlay
                      pw.Stack(
                        alignment: pw.Alignment.center,
                        children: [
                          pw.ClipRRect(
                            horizontalRadius: 8,
                            verticalRadius: 8,
                            child: pw.Image(qrImage, width: 280, height: 280),
                          ),
                          pw.Container(
                            width: 50,
                            height: 50,
                            decoration: pw.BoxDecoration(
                              color: white,
                              borderRadius: pw.BorderRadius.circular(10),
                              border: pw.Border.all(color: borderColor, width: 1.5),
                            ),
                            padding: const pw.EdgeInsets.all(5),
                            child: pw.Image(avdokLogo, fit: pw.BoxFit.contain),
                          ),
                        ],
                      ),

                      pw.SizedBox(height: 14),
                      pw.Container(height: 1, color: PdfColor.fromInt(0xFFF3F4F6)),
                      pw.SizedBox(height: 12),

                      pw.Text(
                        firmName,
                        style: pw.TextStyle(
                          fontSize: 13,
                          fontWeight: pw.FontWeight.bold,
                          color: darkText,
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        'Scan using the Avdok mobile app',
                        style: pw.TextStyle(fontSize: 9, color: mutedText),
                      ),
                    ],
                  ),
                ),

                pw.SizedBox(height: 28),

                // ── How to use steps ─────────────────────────────────
                pw.Text(
                  'HOW TO USE',
                  style: pw.TextStyle(
                    fontSize: 8,
                    fontWeight: pw.FontWeight.bold,
                    color: mutedText,
                    letterSpacing: 1.5,
                  ),
                ),
                pw.SizedBox(height: 12),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.center,
                  children: [
                    _step('1', 'Open\nAvdok App', tertiary),
                    pw.SizedBox(width: 8),
                    _stepArrow(mutedText),
                    pw.SizedBox(width: 8),
                    _step('2', 'Check-In\nor Check-Out', tertiary),
                    pw.SizedBox(width: 8),
                    _stepArrow(mutedText),
                    pw.SizedBox(width: 8),
                    _step('3', 'Scan This\nQR Code', tertiary),
                    pw.SizedBox(width: 8),
                    _stepArrow(mutedText),
                    pw.SizedBox(width: 8),
                    _step('4', 'Attendance\nMarked', tertiary),
                  ],
                ),

                pw.Spacer(),

                // ── Disclaimer ───────────────────────────────────────
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFFFFF8F0),
                    borderRadius: pw.BorderRadius.circular(8),
                    border: pw.Border.all(color: PdfColor.fromInt(0xFFFFE0BB)),
                  ),
                  child: pw.Text(
                    'This QR code is unique to $firmName. Do not share with unauthorized personnel.',
                    style: pw.TextStyle(fontSize: 8, color: PdfColor.fromInt(0xFF92400E)),
                    textAlign: pw.TextAlign.center,
                  ),
                ),

                pw.SizedBox(height: 16),

                // ── Footer ───────────────────────────────────────────
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.center,
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Text(
                      'Powered by ',
                      style: pw.TextStyle(fontSize: 9, color: mutedText),
                    ),
                    pw.SizedBox(
                      width: 22, height: 22,
                      child: pw.Image(avdokLogo, fit: pw.BoxFit.contain),
                    ),
                    pw.SizedBox(width: 5),
                    pw.Text(
                      'Avdok',
                      style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: pw.FontWeight.bold,
                        color: darkText,
                      ),
                    ),
                    pw.Text(
                      '  -  Practice Management Platform',
                      style: pw.TextStyle(fontSize: 9, color: mutedText),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  return doc.save();
}

pw.Widget _step(String number, String label, PdfColor color) {
  return pw.Column(
    children: [
      pw.Container(
        width: 28,
        height: 28,
        decoration: pw.BoxDecoration(
          color: color,
          borderRadius: pw.BorderRadius.circular(14),
        ),
        alignment: pw.Alignment.center,
        child: pw.Text(
          number,
          style: pw.TextStyle(
            fontSize: 12,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.white,
          ),
        ),
      ),
      pw.SizedBox(height: 5),
      pw.Text(
        label,
        style: pw.TextStyle(fontSize: 7.5, color: PdfColor.fromInt(0xFF4B5563)),
        textAlign: pw.TextAlign.center,
      ),
    ],
  );
}

pw.Widget _stepArrow(PdfColor color) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 14),
    child: pw.Text('->', style: pw.TextStyle(fontSize: 12, color: color)),
  );
}

Future<String?> _savePdf(Uint8List bytes, String fileName) async {
  try {
    // dart:io (Platform / Directory / File) is unavailable in the browser, so
    // hand the bytes to the browser as a normal file download instead.
    if (kIsWeb) {
      return await saveFileBytes(
        bytes,
        fileName,
        mimeType: 'application/pdf',
      );
    }

    Directory? dir;

    if (Platform.isAndroid) {
      final downloadsDir = Directory('/storage/emulated/0/Download');
      bool canWrite = true;
      if (downloadsDir.existsSync()) {
        final result = await Process.run('getprop', ['ro.build.version.sdk']);
        final sdk = int.tryParse(result.stdout.toString().trim()) ?? 30;
        if (sdk < 29) {
          final status = await Permission.storage.request();
          canWrite = status.isGranted;
        }
      }
      dir = (canWrite && downloadsDir.existsSync())
          ? downloadsDir
          : await getApplicationDocumentsDirectory();
    } else if (Platform.isIOS) {
      dir = await getApplicationDocumentsDirectory();
    } else {
      dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
    }

    final path = _uniquePath(dir.path, fileName);
    await File(path).writeAsBytes(bytes);
    return path;
  } catch (e) {
    debugPrint('Attendance QR PDF: failed to save file: $e');
    return null;
  }
}

String _uniquePath(String dir, String fileName) {
  final ext = p.extension(fileName);           // '.pdf'
  final base = p.basenameWithoutExtension(fileName); // 'attendance_qr_...'
  var candidate = p.join(dir, fileName);
  var i = 1;
  while (File(candidate).existsSync()) {
    candidate = p.join(dir, '$base ($i)$ext');
    i++;
  }
  return candidate;
}
