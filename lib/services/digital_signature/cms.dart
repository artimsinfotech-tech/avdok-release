import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import 'der.dart';

/// Builds a detached CMS SignedData (RFC 5652) over [documentDigest], the
/// SHA-256 of the PDF byte ranges, as /SubFilter /adbe.pkcs7.detached needs.
///
/// [signDigest] gets the SHA-256 of the DER signed attributes and returns
/// the token's signature: PKCS#1 v1.5 for RSA, raw r||s for EC.
Uint8List buildDetachedCms({
  required Uint8List documentDigest,
  required X509Info signer,
  required List<Uint8List> chain,
  required DateTime signingTime,
  required Uint8List Function(Uint8List attributesDigest) signDigest,
}) {
  final sha256Alg = derSequence([derOid(Oids.sha256), derNull()]);

  Uint8List attribute(String oid, List<int> value) => derSequence([
    derOid(oid),
    derSet([value]),
  ]);

  final attributes = [
    attribute(Oids.contentType, derOid(Oids.data)),
    attribute(Oids.signingTime, derUtcTime(signingTime)),
    attribute(Oids.messageDigest, derOctetString(documentDigest)),
    // ESS signing-certificate-v2: binds the signer certificate (PAdES).
    attribute(
      Oids.signingCertificateV2,
      derSequence([
        derSequence([
          derSequence([derOctetString(sha256.convert(signer.der).bytes)]),
        ]),
      ]),
    ),
  ];

  // The signature covers the attributes encoded as a SET (tag 0x31) ...
  final signedAttrsSet = derSet(attributes);
  final rawSignature = signDigest(
    Uint8List.fromList(sha256.convert(signedAttrsSet).bytes),
  );

  final Uint8List signatureAlg;
  final Uint8List signatureValue;
  if (signer.isEc) {
    signatureAlg = derSequence([derOid(Oids.ecdsaWithSha256)]);
    signatureValue = _ecdsaRawToDer(rawSignature);
  } else {
    signatureAlg = derSequence([derOid(Oids.rsaEncryption), derNull()]);
    signatureValue = rawSignature;
  }

  // ... but is stored as [0] IMPLICIT.
  final signedAttrsImplicit = Uint8List.fromList(signedAttrsSet)..[0] = 0xa0;

  final signerInfo = derSequence([
    derSmallInt(1),
    derSequence([signer.issuerDer, signer.serialDer]),
    sha256Alg,
    signedAttrsImplicit,
    signatureAlg,
    derOctetString(signatureValue),
  ]);

  final signedData = derSequence([
    derSmallInt(1),
    derSet([sha256Alg]),
    derSequence([derOid(Oids.data)]),
    derContext(0, derConcat([signer.der, ...chain])),
    derSet([signerInfo]),
  ]);

  return derSequence([derOid(Oids.signedData), derContext(0, signedData)]);
}

/// PKCS#11 CKM_ECDSA returns r||s; CMS wants SEQUENCE { INTEGER r, INTEGER s }.
Uint8List _ecdsaRawToDer(Uint8List raw) {
  final half = raw.length ~/ 2;
  return derSequence([
    derUnsignedInt(raw.sublist(0, half)),
    derUnsignedInt(raw.sublist(half)),
  ]);
}
