import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:avdok/services/digital_signature/der.dart';
import 'package:avdok/services/digital_signature/pdf_signer.dart';
import 'package:avdok/services/digital_signature/token_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Signs with a key file through openssl instead of a USB token, so the
/// PDF / CMS half of DSC signing can be checked without hardware.
class _SoftSigner extends DscPdfSigner {
  _SoftSigner({required super.certificate, required this.keyPath})
    : super(pin: null, reason: 'Test');

  final String keyPath;

  @override
  Uint8List signDigest(Uint8List digest) {
    final dir = Directory.systemTemp.createTempSync('dsc_sign_');
    final input = File('${dir.path}/d.bin')..writeAsBytesSync(digest);
    final out = '${dir.path}/s.bin';
    final r = Process.runSync('openssl', [
      'pkeyutl', '-sign', '-inkey', keyPath, //
      '-pkeyopt', 'digest:sha256', '-in', input.path, '-out', out,
    ]);
    if (r.exitCode != 0) throw StateError('openssl: ${r.stderr}');
    return File(out).readAsBytesSync();
  }
}

ProcessResult _openssl(List<String> args, String cwd) =>
    Process.runSync('openssl', args, workingDirectory: cwd);

void main() {
  late Directory dir;
  late Uint8List leafDer;
  late Uint8List caDer;

  final hasOpenssl = () {
    try {
      return Process.runSync('openssl', ['version']).exitCode == 0;
    } catch (_) {
      return false;
    }
  }();

  setUpAll(() {
    if (!hasOpenssl) return;
    dir = Directory.systemTemp.createTempSync('dsc_test_');
    final d = dir.path;
    File('$d/leaf.ext').writeAsStringSync(
      'basicConstraints=critical,CA:FALSE\n'
      'keyUsage=critical,digitalSignature,nonRepudiation\n',
    );
    for (final args in [
      [
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-keyout',
        'ca.key',
        '-out',
        'ca.pem',
        '-days',
        '30',
        '-subj',
        '/CN=Test CA/O=Avdok Test',
      ],
      [
        'req',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-keyout',
        'leaf.key',
        '-out',
        'leaf.csr',
        '-subj',
        '/CN=Test Advocate/O=Avdok Test',
      ],
      [
        'x509',
        '-req',
        '-in',
        'leaf.csr',
        '-CA',
        'ca.pem',
        '-CAkey',
        'ca.key',
        '-CAcreateserial',
        '-out',
        'leaf.pem',
        '-days',
        '30',
        '-extfile',
        'leaf.ext',
      ],
      ['x509', '-in', 'leaf.pem', '-outform', 'DER', '-out', 'leaf.der'],
      ['x509', '-in', 'ca.pem', '-outform', 'DER', '-out', 'ca.der'],
    ]) {
      final r = _openssl(args, d);
      if (r.exitCode != 0) fail('openssl ${args.first}: ${r.stderr}');
    }
    leafDer = File('$d/leaf.der').readAsBytesSync();
    caDer = File('$d/ca.der').readAsBytesSync();
  });

  test('X509Info reads a signing certificate and its CA', () {
    final leaf = X509Info.parse(leafDer);
    expect(leaf.subjectName, 'Test Advocate');
    expect(leaf.issuerName, 'Test CA');
    expect(leaf.isRsa, isTrue);
    expect(leaf.isCa, isFalse);
    expect(leaf.canSign, isTrue);
    expect(leaf.isValidAt(DateTime.now()), isTrue);
    expect(
      leaf.isValidAt(DateTime.now().add(const Duration(days: 60))),
      isFalse,
    );

    final ca = X509Info.parse(caDer);
    expect(ca.isCa, isTrue);
    expect(bytesEqual(ca.subjectDer, leaf.issuerDer), isTrue);
  }, skip: hasOpenssl ? false : 'openssl not installed');

  test('signed PDF verifies with openssl and detects tampering', () async {
    final cert = DscCertificate(
      libraryPath: 'unused',
      slotId: 0,
      tokenLabel: 'Test token',
      tokenSerial: '1',
      certDer: leafDer,
      ckaId: Uint8List(0),
      label: 'test',
      protectedAuthPath: false,
      chain: [caDer],
    );
    final signer = _SoftSigner(
      certificate: cert,
      keyPath: '${dir.path}/leaf.key',
    );

    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        build: (_) => pw.Column(
          children: [
            pw.Text('Invoice INV-001'),
            pw.SizedBox(height: 40),
            pw.Signature(
              name: 'Signature1',
              value: signer,
              flags: {PdfAnnotFlags.print},
              child: pw.Container(
                width: 140,
                child: pw.Text('Digitally signed by ${signer.signerName}'),
              ),
            ),
          ],
        ),
      ),
    );
    final pdf = await doc.save();
    final text = latin1.decode(pdf);

    // Structure: a certifying adbe.pkcs7.detached signature.
    expect(text, contains('/SubFilter/adbe.pkcs7.detached'));
    expect(text, contains('/TransformMethod/DocMDP'));
    expect(text, contains('/Perms'));

    final m = RegExp(
      r'/ByteRange\[(\d+) (\d+) (\d+) (\d+) *\]',
    ).firstMatch(text);
    expect(m, isNotNull, reason: 'ByteRange was not filled in');
    final r = [for (var i = 1; i <= 4; i++) int.parse(m!.group(i)!)];
    expect(r[0], 0);
    expect(r[2] + r[3], pdf.length, reason: 'must cover the whole file');
    expect(pdf[r[1]], 0x3c); // '<'
    expect(pdf[r[2] - 1], 0x3e); // '>'

    final hex = latin1.decode(pdf.sublist(r[1] + 1, r[2] - 1));
    final raw = Uint8List.fromList([
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
    final cms = DerNode.parse(raw).encoded;

    final signed = Uint8List.fromList([
      ...pdf.sublist(r[0], r[0] + r[1]),
      ...pdf.sublist(r[2], r[2] + r[3]),
    ]);
    File('${dir.path}/sig.der').writeAsBytesSync(cms);
    File('${dir.path}/data.bin').writeAsBytesSync(signed);
    File('${dir.path}/signed.pdf').writeAsBytesSync(pdf);

    final verify = _openssl([
      'cms',
      '-verify',
      '-binary',
      '-inform',
      'DER',
      '-in',
      'sig.der',
      '-content',
      'data.bin',
      '-CAfile',
      'ca.pem',
      '-purpose',
      'any',
      '-out',
      '/dev/null',
    ], dir.path);
    expect(verify.exitCode, 0, reason: '${verify.stderr}');

    // One changed byte in the signed range must break the signature.
    final tampered = Uint8List.fromList(signed);
    final i = tampered.indexOf(0x49); // an 'I' in the page content
    tampered[i] = 0x4a;
    File('${dir.path}/data.bin').writeAsBytesSync(tampered);
    final bad = _openssl([
      'cms',
      '-verify',
      '-binary',
      '-inform',
      'DER',
      '-in',
      'sig.der',
      '-content',
      'data.bin',
      '-CAfile',
      'ca.pem',
      '-purpose',
      'any',
      '-out',
      '/dev/null',
    ], dir.path);
    expect(bad.exitCode, isNot(0));
  }, skip: hasOpenssl ? false : 'openssl not installed');
}
