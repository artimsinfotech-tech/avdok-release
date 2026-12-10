// The pdf package's signing hook (PdfSignatureBase) needs its low-level
// format types, which it does not export from package:pdf/pdf.dart.
// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show Digest, sha256;
import 'package:flutter/foundation.dart' show protected;
import 'package:pdf/pdf.dart';
import 'package:pdf/src/pdf/format/array.dart';
import 'package:pdf/src/pdf/format/base.dart';
import 'package:pdf/src/pdf/format/dict.dart';
import 'package:pdf/src/pdf/format/num.dart';
import 'package:pdf/src/pdf/format/object_base.dart';
import 'package:pdf/src/pdf/format/stream.dart';
import 'package:pdf/src/pdf/format/string.dart';
import 'package:pdf/src/pdf/obj/object.dart';

import 'cms.dart';
import 'token_service.dart';

/// Signs a PDF made with package:pdf using a DSC token.
///
/// Pass it to a `pw.Signature(value: ...)` widget. While the document is
/// saved, [preSign] reserves /ByteRange and /Contents, then [sign] hashes
/// the finished file around /Contents, has the token sign it and writes the
/// CMS into the reserved space.
///
/// It is a certifying signature with DocMDP P=1: any later change to the
/// file shows as invalid in Adobe Reader and other PDF readers.
///
/// Plain data only: the pdf package saves in a background isolate.
class DscPdfSigner extends PdfSignatureBase {
  DscPdfSigner({
    required this.certificate,
    required this.pin,
    DateTime? signingTime,
    this.reason,
    this.location,
  }) : signingTime = signingTime ?? DateTime.now();

  final DscCertificate certificate;
  final String? pin;
  final DateTime signingTime;
  final String? reason;
  final String? location;

  String get signerName => certificate.info.subjectName;

  /// Bytes reserved for the CMS. A 4096-bit RSA signature with a 4-level
  /// chain is well under 12 KB.
  static const int _contentsBytes = 16384;

  /// "[0000000000 0000000000 0000000000 0000000000]"
  static const int _byteRangeWidth = 45;

  @override
  bool get hasMDP => true;

  @override
  void preSign(PdfObject object, PdfDict params) {
    params['/Filter'] = const PdfName('/Adobe.PPKLite');
    params['/SubFilter'] = const PdfName('/adbe.pkcs7.detached');
    params['/ByteRange'] = const _Raw(
      '[0000000000 0000000000 0000000000 0000000000]',
    );
    params['/Contents'] = _Raw('<${'0' * (_contentsBytes * 2)}>');
    params['/M'] = PdfString.fromDate(signingTime);
    params['/Name'] = PdfString.fromString(signerName);
    if (reason != null) params['/Reason'] = PdfString.fromString(reason!);
    if (location != null) {
      params['/Location'] = PdfString.fromString(location!);
    }
    params['/Reference'] = PdfArray([
      PdfDict.values({
        '/Type': const PdfName('/SigRef'),
        '/TransformMethod': const PdfName('/DocMDP'),
        '/TransformParams': PdfDict.values({
          '/Type': const PdfName('/TransformParams'),
          '/P': const PdfNum(1),
          '/V': const PdfName('/1.2'),
        }),
      }),
    ]);
  }

  @override
  Future<void> sign(
    PdfObject object,
    PdfStream os,
    PdfDict params,
    int? offsetStart,
    int? offsetEnd,
  ) async {
    final file = os.output();
    final start = offsetStart ?? 0;
    final end = offsetEnd ?? file.length;

    final byteRangeAt = _indexOf(
      file,
      latin1.encode('[0000000000 0000000000'),
      start,
      end,
    );
    final contentsAt = _indexOf(
      file,
      latin1.encode('<${'0' * 32}'),
      start,
      end,
    );
    if (byteRangeAt < 0 || contentsAt < 0) {
      throw const DscException(
        DscErrorCode.signFailed,
        'Could not prepare the PDF for signing.',
        detail: 'signature placeholders not found',
      );
    }

    final contentsEnd = contentsAt + _contentsBytes * 2 + 2;
    final range = [0, contentsAt, contentsEnd, file.length - contentsEnd];
    final rangeText = '[${range.join(' ')}';
    final rangeBytes = latin1.encode(
      '${rangeText.padRight(_byteRangeWidth - 1)}]',
    );
    file.setAll(byteRangeAt, rangeBytes);
    os.setBytes(byteRangeAt, rangeBytes);

    final digestSink = _DigestSink();
    sha256.startChunkedConversion(digestSink)
      ..add(Uint8List.sublistView(file, 0, contentsAt))
      ..add(Uint8List.sublistView(file, contentsEnd))
      ..close();
    final digest = digestSink.value!;

    final cms = buildDetachedCms(
      documentDigest: Uint8List.fromList(digest.bytes),
      signer: certificate.info,
      chain: certificate.chain,
      signingTime: signingTime,
      signDigest: signDigest,
    );
    if (cms.length > _contentsBytes) {
      throw DscException(
        DscErrorCode.signFailed,
        'The signature is too large to embed.',
        detail: '${cms.length} bytes',
      );
    }

    final hex = cms
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    os.setBytes(contentsAt + 1, latin1.encode(hex));
  }

  /// Signs the SHA-256 of the CMS signed attributes on the token.
  /// Tests override it to sign with a software key.
  @protected
  Uint8List signDigest(Uint8List digest) =>
      dscSignSync(certificate, pin, digest);

  static int _indexOf(Uint8List data, List<int> needle, int from, int to) {
    final last = (to < data.length ? to : data.length) - needle.length;
    outer:
    for (var i = from; i <= last; i++) {
      for (var j = 0; j < needle.length; j++) {
        if (data[i + j] != needle[j]) continue outer;
      }
      return i;
    }
    return -1;
  }
}

/// Writes its text verbatim: fixed-width placeholders patched after save.
class _Raw extends PdfDataType {
  const _Raw(this.text);

  final String text;

  @override
  void output(PdfObjectBase o, PdfStream s, [int? indent]) {
    s.putBytes(latin1.encode(text));
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
