import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:ffi/ffi.dart';

import 'der.dart';
import 'dsc_models.dart';

/// Talks to DSC USB tokens (ePass2003, ProxKey, SafeNet, mToken, ...)
/// through the vendor's PKCS#11 driver, the same route Adobe and the
/// government portals' signer utilities use.
///
/// Every PKCS#11 call blocks, so the public async calls run in their own
/// isolate. [dscSignSync] is called from inside the PDF isolate.

bool get dscPlatformSupported => Platform.isWindows || Platform.isMacOS;

Future<DscDiscoveryResult> discoverDscCertificates({
  List<String> extraDrivers = const [],
}) {
  if (!dscPlatformSupported) {
    throw const DscException(
      DscErrorCode.unsupported,
      'Digital signatures are available on the Windows and macOS apps only.',
    );
  }
  return Isolate.run(
    () => _discoverSync(extraDrivers),
    debugName: 'dsc_discover',
  );
}

/// Logs in with [pin] and checks the private key is there, without signing.
Future<void> verifyDscPin(DscCertificate cert, String? pin) {
  return Isolate.run(
    () => _withLogin(cert, pin, (_, _, _) {}),
    debugName: 'dsc_verify',
  );
}

/// Signs [digest] (a SHA-256 hash) with the certificate's private key.
/// RSA keys return a PKCS#1 v1.5 signature, EC keys the raw r||s pair.
Uint8List dscSignSync(DscCertificate cert, String? pin, Uint8List digest) {
  late Uint8List result;
  _withLogin(cert, pin, (p11, session, key) {
    if (cert.info.isEc) {
      result = p11.sign(session, key, _ckmEcdsa, digest);
    } else {
      result = p11.sign(
        session,
        key,
        _ckmRsaPkcs,
        Uint8List.fromList([..._sha256DigestInfoPrefix, ...digest]),
      );
    }
  });
  return result;
}

// ── PKCS#11 constants ────────────────────────────────────────────────────────

const _ckrOk = 0x0;
const _ckrDeviceRemoved = 0x32;
const _ckrFunctionCanceled = 0x50;
const _ckrPinIncorrect = 0xa0;
const _ckrPinInvalid = 0xa1;
const _ckrPinLenRange = 0xa2;
const _ckrPinExpired = 0xa3;
const _ckrPinLocked = 0xa4;
const _ckrTokenNotPresent = 0xe0;
const _ckrUserAlreadyLoggedIn = 0x100;
const _ckrBufferTooSmall = 0x150;
const _ckrCryptokiAlreadyInitialized = 0x191;

const _ckfSerialSession = 0x4;
const _ckuUser = 1;

const _ckaClass = 0x0;
const _ckaLabel = 0x3;
const _ckaValue = 0x11;
const _ckaId = 0x102;

const _ckoCertificate = 1;
const _ckoPrivateKey = 3;

const _ckmRsaPkcs = 0x1;
const _ckmEcdsa = 0x1041;

const _ckfProtectedAuthPath = 0x100;
const _ckfUserPinCountLow = 0x10000;
const _ckfUserPinFinalTry = 0x20000;
const _ckfUserPinLocked = 0x40000;

/// DER prefix of a DigestInfo for SHA-256 (RFC 8017, section 9.2).
const _sha256DigestInfoPrefix = [
  0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, //
  0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20,
];

String _rvName(int rv) {
  const names = {
    0x5: 'CKR_GENERAL_ERROR',
    0x6: 'CKR_FUNCTION_FAILED',
    0x7: 'CKR_ARGUMENTS_BAD',
    0x21: 'CKR_DATA_LEN_RANGE',
    0x30: 'CKR_DEVICE_ERROR',
    0x31: 'CKR_DEVICE_MEMORY',
    0x32: 'CKR_DEVICE_REMOVED',
    0x50: 'CKR_FUNCTION_CANCELED',
    0x54: 'CKR_FUNCTION_NOT_SUPPORTED',
    0x68: 'CKR_KEY_FUNCTION_NOT_PERMITTED',
    0x70: 'CKR_MECHANISM_INVALID',
    0xa0: 'CKR_PIN_INCORRECT',
    0xa4: 'CKR_PIN_LOCKED',
    0xb3: 'CKR_SESSION_HANDLE_INVALID',
    0xe0: 'CKR_TOKEN_NOT_PRESENT',
    0x101: 'CKR_USER_NOT_LOGGED_IN',
  };
  final hex = '0x${rv.toRadixString(16).toUpperCase()}';
  return names.containsKey(rv) ? '${names[rv]} ($hex)' : hex;
}

class _RvError implements Exception {
  _RvError(this.function, this.rv);
  final String function;
  final int rv;
  @override
  String toString() => '$function failed: ${_rvName(rv)}';
}

// ── FFI signatures ───────────────────────────────────────────────────────────

typedef _InitN = UnsignedLong Function(Pointer<Void>);
typedef _InitD = int Function(Pointer<Void>);
typedef _GetSlotListN =
    UnsignedLong Function(Uint8, Pointer<UnsignedLong>, Pointer<UnsignedLong>);
typedef _GetSlotListD =
    int Function(int, Pointer<UnsignedLong>, Pointer<UnsignedLong>);
typedef _GetTokenInfoN = UnsignedLong Function(UnsignedLong, Pointer<Uint8>);
typedef _GetTokenInfoD = int Function(int, Pointer<Uint8>);
typedef _OpenSessionN =
    UnsignedLong Function(
      UnsignedLong,
      UnsignedLong,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<UnsignedLong>,
    );
typedef _OpenSessionD =
    int Function(int, int, Pointer<Void>, Pointer<Void>, Pointer<UnsignedLong>);
typedef _HandleN = UnsignedLong Function(UnsignedLong);
typedef _HandleD = int Function(int);
typedef _LoginN =
    UnsignedLong Function(
      UnsignedLong,
      UnsignedLong,
      Pointer<Uint8>,
      UnsignedLong,
    );
typedef _LoginD = int Function(int, int, Pointer<Uint8>, int);
typedef _GetAttrN =
    UnsignedLong Function(
      UnsignedLong,
      UnsignedLong,
      Pointer<Uint8>,
      UnsignedLong,
    );
typedef _GetAttrD = int Function(int, int, Pointer<Uint8>, int);
typedef _FindInitN =
    UnsignedLong Function(UnsignedLong, Pointer<Uint8>, UnsignedLong);
typedef _FindInitD = int Function(int, Pointer<Uint8>, int);
typedef _FindN =
    UnsignedLong Function(
      UnsignedLong,
      Pointer<UnsignedLong>,
      UnsignedLong,
      Pointer<UnsignedLong>,
    );
typedef _FindD =
    int Function(int, Pointer<UnsignedLong>, int, Pointer<UnsignedLong>);
typedef _SignInitN =
    UnsignedLong Function(UnsignedLong, Pointer<Uint8>, UnsignedLong);
typedef _SignInitD = int Function(int, Pointer<Uint8>, int);
typedef _SignN =
    UnsignedLong Function(
      UnsignedLong,
      Pointer<Uint8>,
      UnsignedLong,
      Pointer<Uint8>,
      Pointer<UnsignedLong>,
    );
typedef _SignD =
    int Function(
      int,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      Pointer<UnsignedLong>,
    );
typedef _GetFunctionListN = UnsignedLong Function(Pointer<Pointer<Void>>);
typedef _GetFunctionListD = int Function(Pointer<Pointer<Void>>);

/// CK_ULONG is 32-bit on Windows and 64-bit on macOS.
final int _ulongSize = sizeOf<UnsignedLong>();

/// PKCS#11 structs are packed to 1 byte on Windows, naturally aligned
/// elsewhere. CK_ATTRIBUTE and CK_MECHANISM share one shape:
/// { CK_ULONG type; void* pValue; CK_ULONG len; }.
final int _ptrOffset = Platform.isWindows ? _ulongSize : 8;
final int _lenOffset = _ptrOffset + 8;
final int _attrSize = Platform.isWindows ? _lenOffset + _ulongSize : 24;

void _putUlong(ByteData bd, int offset, int v) => _ulongSize == 4
    ? bd.setUint32(offset, v, Endian.little)
    : bd.setUint64(offset, v, Endian.little);

int _getUlong(ByteData bd, int offset) => _ulongSize == 4
    ? bd.getUint32(offset, Endian.little)
    : bd.getUint64(offset, Endian.little);

class _P11 {
  _P11._(this.path);

  final String path;
  late final _InitD _initialize;
  late final _InitD _finalize;
  late final _GetSlotListD _getSlotList;
  late final _GetTokenInfoD _getTokenInfo;
  late final _OpenSessionD _openSession;
  late final _HandleD _closeSession;
  late final _LoginD _login;
  late final _HandleD _logout;
  late final _GetAttrD _getAttributeValue;
  late final _FindInitD _findObjectsInit;
  late final _FindD _findObjects;
  late final _HandleD _findObjectsFinal;
  late final _SignInitD _signInit;
  late final _SignD _sign;
  bool _initialised = false;

  static _P11 load(String path) {
    final lib = DynamicLibrary.open(path);
    final p = _P11._(path);
    if (!p._bindExports(lib)) p._bindFunctionList(lib);
    return p;
  }

  /// Most drivers export every C_* function by name.
  bool _bindExports(DynamicLibrary lib) {
    const names = [
      'C_Initialize', 'C_Finalize', 'C_GetSlotList', 'C_GetTokenInfo', //
      'C_OpenSession', 'C_CloseSession', 'C_Login', 'C_Logout',
      'C_GetAttributeValue', 'C_FindObjectsInit', 'C_FindObjects',
      'C_FindObjectsFinal', 'C_SignInit', 'C_Sign',
    ];
    if (!names.every(lib.providesSymbol)) return false;
    _initialize = lib.lookupFunction<_InitN, _InitD>('C_Initialize');
    _finalize = lib.lookupFunction<_InitN, _InitD>('C_Finalize');
    _getSlotList = lib.lookupFunction<_GetSlotListN, _GetSlotListD>(
      'C_GetSlotList',
    );
    _getTokenInfo = lib.lookupFunction<_GetTokenInfoN, _GetTokenInfoD>(
      'C_GetTokenInfo',
    );
    _openSession = lib.lookupFunction<_OpenSessionN, _OpenSessionD>(
      'C_OpenSession',
    );
    _closeSession = lib.lookupFunction<_HandleN, _HandleD>('C_CloseSession');
    _login = lib.lookupFunction<_LoginN, _LoginD>('C_Login');
    _logout = lib.lookupFunction<_HandleN, _HandleD>('C_Logout');
    _getAttributeValue = lib.lookupFunction<_GetAttrN, _GetAttrD>(
      'C_GetAttributeValue',
    );
    _findObjectsInit = lib.lookupFunction<_FindInitN, _FindInitD>(
      'C_FindObjectsInit',
    );
    _findObjects = lib.lookupFunction<_FindN, _FindD>('C_FindObjects');
    _findObjectsFinal = lib.lookupFunction<_HandleN, _HandleD>(
      'C_FindObjectsFinal',
    );
    _signInit = lib.lookupFunction<_SignInitN, _SignInitD>('C_SignInit');
    _sign = lib.lookupFunction<_SignN, _SignD>('C_Sign');
    return true;
  }

  /// Fallback: the CK_FUNCTION_LIST table from C_GetFunctionList.
  void _bindFunctionList(DynamicLibrary lib) {
    if (!lib.providesSymbol('C_GetFunctionList')) {
      throw StateError('not a PKCS#11 driver');
    }
    final getList = lib.lookupFunction<_GetFunctionListN, _GetFunctionListD>(
      'C_GetFunctionList',
    );
    final out = calloc<Pointer<Void>>();
    try {
      final rv = getList(out);
      if (rv != _ckrOk) throw _RvError('C_GetFunctionList', rv);
      // CK_VERSION (2 bytes), then the function pointers. Packed on Windows.
      final base = Platform.isWindows ? 2 : 8;
      final table = ByteData.sublistView(
        out.value.cast<Uint8>().asTypedList(base + 8 * 44),
      );
      Pointer<NativeFunction<T>> fn<T extends Function>(int index) =>
          Pointer.fromAddress(table.getUint64(base + 8 * index, Endian.little));

      _initialize = fn<_InitN>(0).asFunction<_InitD>();
      _finalize = fn<_InitN>(1).asFunction<_InitD>();
      _getSlotList = fn<_GetSlotListN>(4).asFunction<_GetSlotListD>();
      _getTokenInfo = fn<_GetTokenInfoN>(6).asFunction<_GetTokenInfoD>();
      _openSession = fn<_OpenSessionN>(12).asFunction<_OpenSessionD>();
      _closeSession = fn<_HandleN>(13).asFunction<_HandleD>();
      _login = fn<_LoginN>(18).asFunction<_LoginD>();
      _logout = fn<_HandleN>(19).asFunction<_HandleD>();
      _getAttributeValue = fn<_GetAttrN>(24).asFunction<_GetAttrD>();
      _findObjectsInit = fn<_FindInitN>(26).asFunction<_FindInitD>();
      _findObjects = fn<_FindN>(27).asFunction<_FindD>();
      _findObjectsFinal = fn<_HandleN>(28).asFunction<_HandleD>();
      _signInit = fn<_SignInitN>(42).asFunction<_SignInitD>();
      _sign = fn<_SignN>(43).asFunction<_SignD>();
    } finally {
      calloc.free(out);
    }
  }

  void initialize() {
    final rv = _initialize(nullptr);
    if (rv != _ckrOk && rv != _ckrCryptokiAlreadyInitialized) {
      throw _RvError('C_Initialize', rv);
    }
    _initialised = true;
  }

  void finalize() {
    if (!_initialised) return;
    _initialised = false;
    try {
      _finalize(nullptr);
    } catch (_) {}
  }

  List<int> slotsWithToken() {
    final count = calloc<UnsignedLong>();
    try {
      var rv = _getSlotList(1, nullptr, count);
      if (rv != _ckrOk) throw _RvError('C_GetSlotList', rv);
      final n = count.value;
      if (n == 0) return const [];
      final slots = calloc<UnsignedLong>(n);
      try {
        rv = _getSlotList(1, slots, count);
        if (rv != _ckrOk) throw _RvError('C_GetSlotList', rv);
        return [for (var i = 0; i < count.value; i++) slots[i]];
      } finally {
        calloc.free(slots);
      }
    } finally {
      calloc.free(count);
    }
  }

  ({String label, String serial, int flags}) tokenInfo(int slot) {
    final buf = calloc<Uint8>(512);
    try {
      final rv = _getTokenInfo(slot, buf);
      if (rv != _ckrOk) throw _RvError('C_GetTokenInfo', rv);
      final bytes = buf.asTypedList(512);
      String text(int from, int len) => latin1
          .decode(bytes.sublist(from, from + len))
          .replaceAll('\u0000', '')
          .trim();
      return (
        label: text(0, 32),
        serial: text(80, 16),
        flags: _getUlong(ByteData.sublistView(bytes), 96),
      );
    } finally {
      calloc.free(buf);
    }
  }

  int openSession(int slot) {
    final h = calloc<UnsignedLong>();
    try {
      final rv = _openSession(slot, _ckfSerialSession, nullptr, nullptr, h);
      if (rv != _ckrOk) throw _RvError('C_OpenSession', rv);
      return h.value;
    } finally {
      calloc.free(h);
    }
  }

  void closeSession(int session) {
    try {
      _closeSession(session);
    } catch (_) {}
  }

  /// Returns the raw C_Login result so callers can word PIN errors.
  int login(int session, String? pin) {
    if (pin == null) return _login(session, _ckuUser, nullptr, 0);
    final bytes = utf8.encode(pin);
    final p = calloc<Uint8>(bytes.isEmpty ? 1 : bytes.length);
    try {
      p.asTypedList(bytes.length).setAll(0, bytes);
      return _login(session, _ckuUser, p, bytes.length);
    } finally {
      // Do not leave the PIN in freed native memory.
      p
          .asTypedList(bytes.isEmpty ? 1 : bytes.length)
          .fillRange(0, bytes.isEmpty ? 1 : bytes.length, 0);
      calloc.free(p);
    }
  }

  void logout(int session) {
    try {
      _logout(session);
    } catch (_) {}
  }

  /// Finds objects of [objectClass], optionally with a given CKA_ID.
  List<int> findObjects(int session, int objectClass, {Uint8List? id}) {
    final classValue = calloc<Uint8>(_ulongSize);
    final idValue = id == null || id.isEmpty
        ? nullptr
        : calloc<Uint8>(id.length);
    final attrCount = idValue == nullptr ? 1 : 2;
    final template = calloc<Uint8>(_attrSize * attrCount);
    final handles = calloc<UnsignedLong>(64);
    final found = calloc<UnsignedLong>();
    try {
      _putUlong(
        ByteData.sublistView(classValue.asTypedList(_ulongSize)),
        0,
        objectClass,
      );
      final t = ByteData.sublistView(
        template.asTypedList(_attrSize * attrCount),
      );
      _writeAttr(t, 0, _ckaClass, classValue, _ulongSize);
      if (idValue != nullptr) {
        idValue.asTypedList(id!.length).setAll(0, id);
        _writeAttr(t, 1, _ckaId, idValue, id.length);
      }

      var rv = _findObjectsInit(session, template, attrCount);
      if (rv != _ckrOk) throw _RvError('C_FindObjectsInit', rv);
      final out = <int>[];
      try {
        while (true) {
          rv = _findObjects(session, handles, 64, found);
          if (rv != _ckrOk) throw _RvError('C_FindObjects', rv);
          final n = found.value;
          for (var i = 0; i < n; i++) {
            out.add(handles[i]);
          }
          if (n < 64) break;
        }
      } finally {
        _findObjectsFinal(session);
      }
      return out;
    } finally {
      calloc.free(classValue);
      if (idValue != nullptr) calloc.free(idValue);
      calloc.free(template);
      calloc.free(handles);
      calloc.free(found);
    }
  }

  /// Reads one attribute; null when the object does not have it.
  Uint8List? attribute(int session, int object, int type) {
    final template = calloc<Uint8>(_attrSize);
    try {
      final t = ByteData.sublistView(template.asTypedList(_attrSize));
      _writeAttr(t, 0, type, nullptr, 0);
      var rv = _getAttributeValue(session, object, template, 1);
      if (rv != _ckrOk) return null;
      final len = _getUlong(t, _lenOffset);
      // CK_UNAVAILABLE_INFORMATION is all ones.
      if (len == 0 || len > 1 << 24) return Uint8List(0);
      final value = calloc<Uint8>(len);
      try {
        _writeAttr(t, 0, type, value, len);
        rv = _getAttributeValue(session, object, template, 1);
        if (rv != _ckrOk) return null;
        return Uint8List.fromList(value.asTypedList(_getUlong(t, _lenOffset)));
      } finally {
        calloc.free(value);
      }
    } finally {
      calloc.free(template);
    }
  }

  Uint8List sign(int session, int key, int mechanism, Uint8List data) {
    final mech = calloc<Uint8>(_attrSize);
    final input = calloc<Uint8>(data.length);
    final sigLen = calloc<UnsignedLong>();
    var outSize = 1024;
    var out = calloc<Uint8>(outSize);
    try {
      _writeAttr(
        ByteData.sublistView(mech.asTypedList(_attrSize)),
        0,
        mechanism,
        nullptr,
        0,
      );
      input.asTypedList(data.length).setAll(0, data);

      var rv = _signInit(session, mech, key);
      if (rv != _ckrOk) throw _RvError('C_SignInit', rv);
      sigLen.value = outSize;
      rv = _sign(session, input, data.length, out, sigLen);
      if (rv == _ckrBufferTooSmall && sigLen.value > outSize) {
        // The operation is still active after CKR_BUFFER_TOO_SMALL.
        calloc.free(out);
        outSize = sigLen.value;
        out = calloc<Uint8>(outSize);
        rv = _sign(session, input, data.length, out, sigLen);
      }
      if (rv != _ckrOk) throw _RvError('C_Sign', rv);
      return Uint8List.fromList(out.asTypedList(sigLen.value));
    } finally {
      calloc.free(mech);
      calloc.free(input);
      calloc.free(sigLen);
      calloc.free(out);
    }
  }

  static void _writeAttr(
    ByteData t,
    int index,
    int type,
    Pointer<Uint8> value,
    int len,
  ) {
    final o = index * _attrSize;
    _putUlong(t, o, type);
    t.setUint64(o + _ptrOffset, value.address, Endian.little);
    _putUlong(t, o + _lenOffset, len);
  }
}

// ── Driver discovery ─────────────────────────────────────────────────────────

/// Driver file names of the DSC tokens common in India. Anything else
/// that looks like a PKCS#11 driver is picked up by the folder scan.
const _windowsDriverNames = [
  'eps2003csp11.dll', // ePass2003
  'eps2003csp11v2.dll',
  'SignatureP11.dll', // ProxKey (WatchData)
  'wdpkcs.dll',
  'eTPKCS11.dll', // SafeNet / Gemalto eToken
  'CryptoIDA_pkcs11.dll', // mToken CryptoID
  'TRUSTKEYP11.dll',
  'opensc-pkcs11.dll',
];

const _macDriverPaths = [
  '/usr/local/lib/libcastle.1.0.0.dylib', // ePass2003
  '/usr/local/lib/libcastle_v2.1.0.0.dylib',
  '/usr/local/lib/libwdpkcs_SignatureP11.dylib', // ProxKey
  '/usr/local/lib/libwdpkcs.dylib',
  '/usr/local/lib/libeTPkcs11.dylib', // SafeNet
  '/usr/local/lib/libcryptoid_pkcs11.dylib', // mToken
  '/Library/OpenSC/lib/opensc-pkcs11.so',
  '/opt/homebrew/lib/opensc-pkcs11.so',
];

final _driverName = RegExp(
  r'(pkcs11|csp11|p11v?\d*\.(dll|dylib|so)$|libcastle|wdpkcs)',
  caseSensitive: false,
);

List<String> _candidateDrivers(List<String> extra) {
  final out = <String>[];
  final seen = <String>{};
  void add(String path) {
    final key = Platform.isWindows ? path.toLowerCase() : path;
    if (seen.contains(key)) return;
    try {
      if (!File(path).existsSync()) return;
    } catch (_) {
      return;
    }
    seen.add(key);
    out.add(path);
  }

  void scan(String dir, {int depth = 0}) {
    try {
      for (final e in Directory(dir).listSync(followLinks: false)) {
        if (e is Directory) {
          if (depth > 0) scan(e.path, depth: depth - 1);
          continue;
        }
        final lower = _fileName(e.path).toLowerCase();
        final isLib = Platform.isWindows
            ? lower.endsWith('.dll')
            : lower.endsWith('.dylib') || lower.endsWith('.so');
        if (isLib && _driverName.hasMatch(lower)) add(e.path);
      }
    } catch (_) {}
  }

  extra.forEach(add);
  if (Platform.isWindows) {
    final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final system32 = '$root\\System32';
    for (final n in _windowsDriverNames) {
      add('$system32\\$n');
    }
    scan(system32);
  } else if (Platform.isMacOS) {
    _macDriverPaths.forEach(add);
    scan('/usr/local/lib', depth: 2);
    scan('/Library/OpenSC/lib');
  }
  return out;
}

String _fileName(String path) => path.split(RegExp(r'[\\/]')).last;

DscDiscoveryResult _discoverSync(List<String> extraDrivers) {
  final certificates = <DscCertificate>[];
  final drivers = <String>[];
  final problems = <String>[];
  final seenCerts = <String>{};

  for (final path in _candidateDrivers(extraDrivers)) {
    _P11 p11;
    try {
      p11 = _P11.load(path);
    } catch (e) {
      // Folder-scan hits that are not PKCS#11 drivers are expected; only
      // report drivers the user picked.
      if (extraDrivers.contains(path)) {
        problems.add('${_fileName(path)}: could not load ($e)');
      }
      continue;
    }
    try {
      p11.initialize();
      drivers.add(path);
      for (final slot in p11.slotsWithToken()) {
        final token = p11.tokenInfo(slot);
        final session = p11.openSession(slot);
        try {
          final onToken = <({Uint8List der, Uint8List id, String label})>[];
          for (final h in p11.findObjects(session, _ckoCertificate)) {
            final der = p11.attribute(session, h, _ckaValue);
            if (der == null || der.isEmpty) continue;
            final label = p11.attribute(session, h, _ckaLabel);
            onToken.add((
              der: der,
              id: p11.attribute(session, h, _ckaId) ?? Uint8List(0),
              label: label == null
                  ? ''
                  : utf8.decode(label, allowMalformed: true).trim(),
            ));
          }

          final parsed = <X509Info?>[];
          for (final c in onToken) {
            try {
              parsed.add(X509Info.parse(c.der));
            } catch (_) {
              parsed.add(null);
            }
          }
          final readable = parsed.whereType<X509Info>().toList();

          for (var i = 0; i < onToken.length; i++) {
            final info = parsed[i];
            if (info == null || info.isCa || !info.canSign) {
              continue;
            }
            if (!info.isRsa && !info.isEc) continue;
            final key = base64.encode(sha256.convert(onToken[i].der).bytes);
            if (!seenCerts.add(key)) continue;
            certificates.add(
              DscCertificate(
                libraryPath: path,
                slotId: slot,
                tokenLabel: token.label,
                tokenSerial: token.serial,
                certDer: onToken[i].der,
                ckaId: onToken[i].id,
                label: onToken[i].label,
                protectedAuthPath: token.flags & _ckfProtectedAuthPath != 0,
                chain: _chainFor(info, readable),
              ),
            );
          }
        } finally {
          p11.closeSession(session);
        }
      }
    } catch (e) {
      problems.add('${_fileName(path)}: $e');
    } finally {
      p11.finalize();
    }
  }

  return DscDiscoveryResult(
    certificates: certificates,
    driversLoaded: drivers,
    problems: problems,
  );
}

/// Issuer certificates for [leaf] among [all], nearest first.
List<Uint8List> _chainFor(X509Info leaf, List<X509Info> all) {
  final chain = <Uint8List>[];
  var current = leaf;
  for (var depth = 0; depth < 5; depth++) {
    if (bytesEqual(current.issuerDer, current.subjectDer)) break;
    X509Info? issuer;
    for (final c in all) {
      if (identical(c, current)) continue;
      if (bytesEqual(c.subjectDer, current.issuerDer)) {
        issuer = c;
        break;
      }
    }
    if (issuer == null || chain.any((d) => bytesEqual(d, issuer!.der))) break;
    chain.add(issuer.der);
    current = issuer;
  }
  return chain;
}

// ── Login, key lookup ────────────────────────────────────────────────────────

/// Opens the token holding [cert], logs in, finds its private key and runs
/// [body]. Always logs out and finalises.
void _withLogin(
  DscCertificate cert,
  String? pin,
  void Function(_P11 p11, int session, int key) body,
) {
  final _P11 p11;
  try {
    p11 = _P11.load(cert.libraryPath);
  } catch (e) {
    throw DscException(
      DscErrorCode.noDriver,
      'The token driver could not be loaded.',
      detail: '${_fileName(cert.libraryPath)}: $e',
    );
  }
  try {
    p11.initialize();
    final slot = _slotHolding(p11, cert);
    final session = p11.openSession(slot);
    try {
      final rv = p11.login(session, cert.protectedAuthPath ? null : pin);
      if (rv != _ckrOk && rv != _ckrUserAlreadyLoggedIn) {
        throw _pinError(p11, slot, rv);
      }
      try {
        body(p11, session, _privateKeyFor(p11, session, cert));
      } finally {
        p11.logout(session);
      }
    } finally {
      p11.closeSession(session);
    }
  } on DscException {
    rethrow;
  } on _RvError catch (e) {
    if (e.rv == _ckrDeviceRemoved || e.rv == _ckrTokenNotPresent) {
      throw DscException(
        DscErrorCode.tokenRemoved,
        'The DSC token was removed. Plug it in and try again.',
        detail: e.toString(),
      );
    }
    if (e.rv == _ckrFunctionCanceled) {
      throw DscException(
        DscErrorCode.signFailed,
        'Signing was cancelled on the token.',
        detail: e.toString(),
      );
    }
    throw DscException(
      DscErrorCode.signFailed,
      'The token could not sign the document.',
      detail: e.toString(),
    );
  } finally {
    p11.finalize();
  }
}

/// The slot the token is in now. The remembered slot first; tokens can move
/// slots when re-plugged.
int _slotHolding(_P11 p11, DscCertificate cert) {
  final slots = p11.slotsWithToken();
  final ordered = [
    if (slots.contains(cert.slotId)) cert.slotId,
    ...slots.where((s) => s != cert.slotId),
  ];
  for (final slot in ordered) {
    final session = p11.openSession(slot);
    try {
      for (final h in p11.findObjects(session, _ckoCertificate)) {
        final der = p11.attribute(session, h, _ckaValue);
        if (der != null && bytesEqual(der, cert.certDer)) return slot;
      }
    } finally {
      p11.closeSession(session);
    }
  }
  throw const DscException(
    DscErrorCode.tokenRemoved,
    'The selected digital signature is not connected. Plug in the DSC '
    'token and try again.',
  );
}

DscException _pinError(_P11 p11, int slot, int rv) {
  var flags = 0;
  try {
    flags = p11.tokenInfo(slot).flags;
  } catch (_) {}
  if (rv == _ckrPinLocked || flags & _ckfUserPinLocked != 0) {
    return const DscException(
      DscErrorCode.pinLocked,
      'The token PIN is locked after too many wrong attempts. Unlock it '
      'with the token vendor\'s utility, then try again.',
    );
  }
  if (rv == _ckrPinIncorrect || rv == _ckrPinInvalid || rv == _ckrPinLenRange) {
    final hint = flags & _ckfUserPinFinalTry != 0
        ? ' One attempt left before the token locks.'
        : flags & _ckfUserPinCountLow != 0
        ? ' Only a few attempts are left before the token locks.'
        : '';
    return DscException(DscErrorCode.wrongPin, 'Incorrect PIN.$hint');
  }
  if (rv == _ckrPinExpired) {
    return const DscException(
      DscErrorCode.wrongPin,
      'The token PIN has expired. Change it with the token vendor\'s '
      'utility, then try again.',
    );
  }
  if (rv == _ckrFunctionCanceled) {
    return const DscException(
      DscErrorCode.wrongPin,
      'PIN entry was cancelled on the token.',
    );
  }
  return DscException(
    DscErrorCode.signFailed,
    'Could not log in to the token.',
    detail: 'C_Login: ${_rvName(rv)}',
  );
}

int _privateKeyFor(_P11 p11, int session, DscCertificate cert) {
  if (cert.ckaId.isNotEmpty) {
    final byId = p11.findObjects(session, _ckoPrivateKey, id: cert.ckaId);
    if (byId.isNotEmpty) return byId.first;
  }
  final all = p11.findObjects(session, _ckoPrivateKey);
  if (all.length == 1) return all.first;
  if (cert.label.isNotEmpty) {
    for (final h in all) {
      final label = p11.attribute(session, h, _ckaLabel);
      if (label != null &&
          utf8.decode(label, allowMalformed: true).trim() == cert.label) {
        return h;
      }
    }
  }
  throw const DscException(
    DscErrorCode.keyNotFound,
    'The private key for this certificate was not found on the token.',
  );
}
