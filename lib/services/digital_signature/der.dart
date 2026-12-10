import 'dart:convert';
import 'dart:typed_data';

/// Minimal DER reader / writer: just enough ASN.1 to read X.509
/// certificates and build a CMS (PKCS#7) SignedData for PDF signing.

// ── Reading ──────────────────────────────────────────────────────────────────

class DerNode {
  DerNode._(this._data, this.start, this.tag, this.headerLength, this.length);

  final Uint8List _data;

  /// Offset of the tag byte in the source buffer.
  final int start;
  final int tag;
  final int headerLength;
  final int length;

  int get end => start + headerLength + length;

  /// The whole TLV, exactly as encoded.
  Uint8List get encoded => Uint8List.sublistView(_data, start, end);

  /// The value bytes only.
  Uint8List get value =>
      Uint8List.sublistView(_data, start + headerLength, end);

  bool get isConstructed => tag & 0x20 != 0;

  /// Child nodes of a constructed value (SEQUENCE, SET, [n] EXPLICIT ...).
  List<DerNode> get children {
    final out = <DerNode>[];
    var pos = start + headerLength;
    while (pos < end) {
      final child = DerNode.parse(_data, pos);
      out.add(child);
      pos = child.end;
    }
    return out;
  }

  static DerNode parse(Uint8List data, [int offset = 0]) {
    if (offset + 2 > data.length) {
      throw const FormatException('DER: truncated header');
    }
    final tag = data[offset];
    if (tag & 0x1f == 0x1f) {
      throw const FormatException('DER: multi-byte tags are not supported');
    }
    var pos = offset + 1;
    var len = data[pos++];
    if (len & 0x80 != 0) {
      final n = len & 0x7f;
      if (n == 0 || n > 4) throw const FormatException('DER: bad length');
      len = 0;
      for (var i = 0; i < n; i++) {
        len = (len << 8) | data[pos++];
      }
    }
    final header = pos - offset;
    if (offset + header + len > data.length) {
      throw const FormatException('DER: value runs past the end');
    }
    return DerNode._(data, offset, tag, header, len);
  }

  String get oid => decodeOid(value);

  /// Decodes the common ASN.1 string types to a Dart string.
  String get string {
    switch (tag) {
      case 0x1e: // BMPString (UTF-16BE)
        final v = value;
        final units = <int>[];
        for (var i = 0; i + 1 < v.length; i += 2) {
          units.add((v[i] << 8) | v[i + 1]);
        }
        return String.fromCharCodes(units);
      case 0x0c: // UTF8String
        return utf8.decode(value, allowMalformed: true);
      default: // Printable, IA5, T61, Visible ...
        return latin1.decode(value);
    }
  }

  /// UTCTime / GeneralizedTime as a UTC DateTime.
  DateTime get time {
    final s = latin1.decode(value).replaceAll('Z', '');
    int year;
    String rest;
    if (tag == 0x17) {
      final yy = int.parse(s.substring(0, 2));
      year = yy >= 50 ? 1900 + yy : 2000 + yy;
      rest = s.substring(2);
    } else {
      year = int.parse(s.substring(0, 4));
      rest = s.substring(4);
    }
    int part(int i) =>
        rest.length >= i + 2 ? int.parse(rest.substring(i, i + 2)) : 0;
    return DateTime.utc(year, part(0), part(2), part(4), part(6), part(8));
  }
}

String decodeOid(Uint8List bytes) {
  if (bytes.isEmpty) return '';
  final parts = <int>[];
  final first = bytes[0];
  parts
    ..add(first < 80 ? first ~/ 40 : 2)
    ..add(first < 80 ? first % 40 : first - 80);
  var v = 0;
  for (var i = 1; i < bytes.length; i++) {
    v = (v << 7) | (bytes[i] & 0x7f);
    if (bytes[i] & 0x80 == 0) {
      parts.add(v);
      v = 0;
    }
  }
  return parts.join('.');
}

// ── Writing ──────────────────────────────────────────────────────────────────

Uint8List derTlv(int tag, List<int> value) {
  final len = value.length;
  final List<int> lenBytes;
  if (len < 0x80) {
    lenBytes = [len];
  } else {
    final b = <int>[];
    var l = len;
    while (l > 0) {
      b.insert(0, l & 0xff);
      l >>= 8;
    }
    lenBytes = [0x80 | b.length, ...b];
  }
  return Uint8List.fromList([tag, ...lenBytes, ...value]);
}

Uint8List derConcat(Iterable<List<int>> parts) {
  final b = BytesBuilder(copy: false);
  for (final p in parts) {
    b.add(p);
  }
  return b.toBytes();
}

Uint8List derSequence(Iterable<List<int>> items) =>
    derTlv(0x30, derConcat(items));

/// A SET OF, with members sorted as DER requires.
Uint8List derSet(Iterable<List<int>> items) {
  final sorted = items.toList()..sort(_compareBytes);
  return derTlv(0x31, derConcat(sorted));
}

Uint8List derOctetString(List<int> v) => derTlv(0x04, v);

Uint8List derNull() => Uint8List.fromList([0x05, 0x00]);

Uint8List derSmallInt(int v) {
  assert(v >= 0 && v < 128);
  return Uint8List.fromList([0x02, 0x01, v]);
}

/// INTEGER from unsigned big-endian bytes (adds a sign byte when needed).
Uint8List derUnsignedInt(List<int> bytes) {
  var b = bytes.toList();
  while (b.length > 1 && b[0] == 0 && b[1] & 0x80 == 0) {
    b = b.sublist(1);
  }
  if (b.isEmpty) b = [0];
  if (b[0] & 0x80 != 0) b = [0, ...b];
  return derTlv(0x02, b);
}

/// [n] EXPLICIT, or [n] IMPLICIT for a constructed type when the content
/// is the inner value.
Uint8List derContext(int n, List<int> content) => derTlv(0xa0 | n, content);

Uint8List derOid(String oid) {
  final parts = oid.split('.').map(int.parse).toList();
  final out = <int>[parts[0] * 40 + parts[1]];
  for (var i = 2; i < parts.length; i++) {
    var v = parts[i];
    final stack = <int>[v & 0x7f];
    v >>= 7;
    while (v > 0) {
      stack.insert(0, (v & 0x7f) | 0x80);
      v >>= 7;
    }
    out.addAll(stack);
  }
  return derTlv(0x06, out);
}

Uint8List derUtcTime(DateTime t) {
  final u = t.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  final s =
      '${two(u.year % 100)}${two(u.month)}${two(u.day)}'
      '${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
  return derTlv(0x17, latin1.encode(s));
}

int _compareBytes(List<int> a, List<int> b) {
  final n = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}

// ── X.509 ────────────────────────────────────────────────────────────────────

class Oids {
  static const commonName = '2.5.4.3';
  static const organization = '2.5.4.10';
  static const keyUsage = '2.5.29.15';
  static const basicConstraints = '2.5.29.19';
  static const rsaEncryption = '1.2.840.113549.1.1.1';
  static const ecPublicKey = '1.2.840.10045.2.1';
  static const sha256 = '2.16.840.1.101.3.4.2.1';
  static const ecdsaWithSha256 = '1.2.840.10045.4.3.2';
  static const data = '1.2.840.113549.1.7.1';
  static const signedData = '1.2.840.113549.1.7.2';
  static const contentType = '1.2.840.113549.1.9.3';
  static const messageDigest = '1.2.840.113549.1.9.4';
  static const signingTime = '1.2.840.113549.1.9.5';
  static const signingCertificateV2 = '1.2.840.113549.1.9.16.2.47';
}

/// The fields of an X.509 certificate this feature needs.
class X509Info {
  X509Info._({
    required this.der,
    required this.serialDer,
    required this.serialHex,
    required this.issuerDer,
    required this.subjectDer,
    required this.subject,
    required this.issuer,
    required this.notBefore,
    required this.notAfter,
    required this.publicKeyOid,
    required this.isCa,
    required this.canSign,
  });

  final Uint8List der;

  /// The serial number INTEGER, exactly as encoded.
  final Uint8List serialDer;
  final String serialHex;

  /// The issuer / subject Name SEQUENCE, exactly as encoded.
  final Uint8List issuerDer;
  final Uint8List subjectDer;

  /// Attribute OID -> value, e.g. CN, O.
  final Map<String, String> subject;
  final Map<String, String> issuer;
  final DateTime notBefore;
  final DateTime notAfter;
  final String publicKeyOid;
  final bool isCa;

  /// False when keyUsage is present and allows neither digitalSignature
  /// nor nonRepudiation (for example an encryption-only certificate).
  final bool canSign;

  String get subjectName =>
      subject[Oids.commonName] ?? subject[Oids.organization] ?? 'Unknown';
  String get issuerName =>
      issuer[Oids.commonName] ?? issuer[Oids.organization] ?? 'Unknown';

  bool get isRsa => publicKeyOid == Oids.rsaEncryption;
  bool get isEc => publicKeyOid == Oids.ecPublicKey;

  bool isValidAt(DateTime t) =>
      !t.toUtc().isBefore(notBefore) && !t.toUtc().isAfter(notAfter);

  static X509Info parse(Uint8List der) {
    final cert = DerNode.parse(der);
    final tbs = cert.children.first.children;
    var i = 0;
    if (tbs[i].tag == 0xa0) i++; // [0] version
    final serial = tbs[i++];
    i++; // signature algorithm
    final issuer = tbs[i++];
    final validity = tbs[i++].children;
    final subject = tbs[i++];
    final spki = tbs[i++];
    final keyOid = spki.children.first.children.first.oid;

    var isCa = false;
    var canSign = true;
    for (; i < tbs.length; i++) {
      if (tbs[i].tag != 0xa3) continue;
      for (final ext in tbs[i].children.first.children) {
        final parts = ext.children;
        final oid = parts.first.oid;
        final valueOctets = parts.last.value;
        if (oid == Oids.basicConstraints) {
          final seq = DerNode.parse(valueOctets).children;
          if (seq.isNotEmpty && seq.first.tag == 0x01) {
            isCa = seq.first.value.isNotEmpty && seq.first.value[0] != 0;
          }
        } else if (oid == Oids.keyUsage) {
          final bits = DerNode.parse(valueOctets).value;
          final first = bits.length > 1 ? bits[1] : 0;
          // bit 0 = digitalSignature, bit 1 = nonRepudiation
          canSign = first & 0xc0 != 0;
        }
      }
    }

    final serialBytes = serial.value;
    return X509Info._(
      der: der,
      serialDer: Uint8List.fromList(serial.encoded),
      serialHex: serialBytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join()
          .toUpperCase(),
      issuerDer: Uint8List.fromList(issuer.encoded),
      subjectDer: Uint8List.fromList(subject.encoded),
      subject: _readName(subject),
      issuer: _readName(issuer),
      notBefore: validity[0].time,
      notAfter: validity[1].time,
      publicKeyOid: keyOid,
      isCa: isCa,
      canSign: canSign,
    );
  }

  static Map<String, String> _readName(DerNode node) {
    final out = <String, String>{};
    for (final rdn in node.children) {
      for (final atv in rdn.children) {
        final kv = atv.children;
        if (kv.length < 2) continue;
        out.putIfAbsent(kv[0].oid, () => kv[1].string);
      }
    }
    return out;
  }
}

bool bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
