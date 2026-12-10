import 'dart:typed_data';

import 'dsc_models.dart';

/// Web build: browsers cannot reach USB DSC tokens.

bool get dscPlatformSupported => false;

const _unsupported = DscException(
  DscErrorCode.unsupported,
  'Digital signatures are available on the Windows and macOS apps only.',
);

Future<DscDiscoveryResult> discoverDscCertificates({
  List<String> extraDrivers = const [],
}) async => throw _unsupported;

Future<void> verifyDscPin(DscCertificate cert, String? pin) async =>
    throw _unsupported;

Uint8List dscSignSync(DscCertificate cert, String? pin, Uint8List digest) =>
    throw _unsupported;
