import 'dart:typed_data';

import 'der.dart';

/// Why a token operation failed. The UI picks its wording from this.
enum DscErrorCode {
  /// Not Windows / macOS.
  unsupported,

  /// No PKCS#11 driver found, or none of them could be loaded.
  noDriver,

  /// Drivers loaded but no signing certificate on any token.
  noCertificate,

  /// The chosen token / certificate is no longer plugged in.
  tokenRemoved,
  wrongPin,
  pinLocked,
  keyNotFound,
  signFailed,
}

/// A failure the user should see. Plain data so it crosses isolates intact.
class DscException implements Exception {
  const DscException(this.code, this.message, {this.detail});

  final DscErrorCode code;
  final String message;

  /// Technical detail (driver, PKCS#11 return code) shown in smaller text.
  final String? detail;

  @override
  String toString() => detail == null ? message : '$message ($detail)';
}

/// A signing certificate found on a token, plus where to find it again.
/// Plain data only: it is sent into the PDF isolate.
class DscCertificate {
  DscCertificate({
    required this.libraryPath,
    required this.slotId,
    required this.tokenLabel,
    required this.tokenSerial,
    required this.certDer,
    required this.ckaId,
    required this.label,
    required this.protectedAuthPath,
    required this.chain,
  });

  /// The PKCS#11 driver that exposed this certificate.
  final String libraryPath;
  final int slotId;
  final String tokenLabel;
  final String tokenSerial;
  final Uint8List certDer;

  /// CKA_ID, used to find the matching private key.
  final Uint8List ckaId;
  final String label;

  /// The token has its own PIN pad / PIN prompt, so Avdok must not ask.
  final bool protectedAuthPath;

  /// Issuer certificates found on the same token, nearest first.
  final List<Uint8List> chain;

  X509Info? _info;
  X509Info get info => _info ??= X509Info.parse(certDer);
}

class DscDiscoveryResult {
  const DscDiscoveryResult({
    required this.certificates,
    required this.driversLoaded,
    required this.problems,
  });

  final List<DscCertificate> certificates;

  /// Paths of drivers that loaded and initialised.
  final List<String> driversLoaded;

  /// Per-driver problems, for the "nothing found" dialog.
  final List<String> problems;
}
