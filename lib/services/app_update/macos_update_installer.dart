import 'dart:async';
import 'dart:io';

import 'app_update_files.dart';
import 'release_version.dart';
import 'update_downloader.dart';
import 'update_process.dart';
import 'update_scripts.dart';

/// An update that could not be prepared or started. [message] is plain enough
/// to show to the user.
class UpdateInstallException implements Exception {
  const UpdateInstallException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The build in the download turned out not to be newer than the one running.
class UpdateNotNewerException extends UpdateInstallException {
  const UpdateNotNewerException(super.message);
}

/// A downloaded update turned into the form the swap needs.
class StagedUpdate {
  const StagedUpdate({required this.artifactPath, this.version});

  /// The prepared `.app` bundle.
  final String artifactPath;
  final ReleaseVersion? version;
}

/// Updates the running `Avdok.app` in place.
///
/// The download (a `.dmg` or a `.zip`) is opened, the app inside it is copied
/// out and checked — same bundle id, newer, signature valid, same developer —
/// and left in the updates folder. Swapping it over the running bundle waits
/// for the app to quit; see [buildMacosApplyScript].
class MacosUpdateInstaller {
  MacosUpdateInstaller({String? executablePath, UpdateProcessRunner? run})
    : _executable = executablePath ?? Platform.resolvedExecutable,
      _run = run ?? runUpdateProcess;

  final String _executable;
  final UpdateProcessRunner _run;

  static final _bundlePattern = RegExp(r'^(.*\.app)/Contents/MacOS/[^/]+$');

  /// The `.app` the app is running from, or null when it is not in a bundle
  /// (a bare `dart` binary, the test runner).
  late final String? bundlePath = _bundlePattern
      .firstMatch(_executable)
      ?.group(1);

  String get targetPath => bundlePath ?? _executable;

  Future<ReleaseVersion?> installedVersion() async {
    final bundle = bundlePath;
    if (bundle == null) return null;
    return ReleaseVersion.fromParts(
      await _plist(bundle, 'CFBundleShortVersionString') ?? '',
      await _plist(bundle, 'CFBundleVersion'),
    );
  }

  Future<String?> unsupportedReason() async {
    final bundle = bundlePath;
    if (bundle == null) return 'Avdok is not running from an app bundle.';
    if (bundle.contains('/build/macos/Build/Products/')) {
      // `flutter run --release` runs the app from its build folder; replacing
      // that would pull the app out from under the developer's own session.
      return 'This copy of Avdok is running from a Flutter build folder.';
    }
    if (bundle.contains('/AppTranslocation/')) {
      // Gatekeeper runs a downloaded app from a read-only copy until it is
      // moved; the real bundle is somewhere else.
      return 'macOS opened Avdok from a temporary read-only location. '
          'Move it to Applications and open it again.';
    }
    final parent = File(bundle).parent;
    final probe = File(
      '${parent.path}/.avdok-update-probe-$pid-${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await probe.create();
      await probe.delete();
    } on FileSystemException {
      return 'Avdok cannot replace itself in ${parent.path}: the folder is '
          'not writable.';
    }
    return null;
  }

  Future<StagedUpdate> stage(
    DownloadedUpdate download, {
    required Directory stagingDir,
    required ReleaseVersion running,
    required void Function(String message) log,
  }) async {
    final identity = await _runningIdentity();
    await stagingDir.create(recursive: true);

    final Directory app;
    if (await _isZip(download.file)) {
      app = await _appFromZip(download.file, stagingDir, identity, log);
    } else {
      app = await _appFromDiskImage(download.file, stagingDir, identity, log);
    }

    log('verifying ${_basename(app.path)}');
    final version = await _verify(app, identity, running);
    return StagedUpdate(artifactPath: app.path, version: version);
  }

  Future<bool> isIntact(PendingUpdate pending) async =>
      File('${pending.artifactPath}/Contents/Info.plist').exists();

  Future<void> startHelper(
    PendingUpdate pending, {
    required int appPid,
    required AppUpdatePaths paths,
  }) async {
    final script = buildMacosApplyScript(
      appPid: appPid,
      target: pending.targetPath,
      staged: pending.artifactPath,
      relaunchFlag: paths.relaunchFlag.path,
      tokenFile: paths.helperToken.path,
      token: pending.token,
      resultFile: paths.applyResult.path,
      logFile: paths.applyLog.path,
      lockDir: paths.applyLock.path,
    );
    await paths.root.create(recursive: true);
    // A copy for anyone investigating. The shell is handed the text itself, so
    // rewriting this file can never disturb a helper that is already waiting.
    await paths.macScript.writeAsString(script);
    // Detached: the helper must outlive the app that starts it.
    await Process.start('/bin/sh', [
      '-c',
      script,
    ], mode: ProcessStartMode.detached);
  }

  // ── Opening the download ─────────────────────────────────────────────────

  Future<Directory> _appFromDiskImage(
    File image,
    Directory stagingDir,
    _Identity identity,
    void Function(String) log,
  ) async {
    final mount = Directory('${stagingDir.path}/mnt');
    await mount.create(recursive: true);
    log('opening ${_basename(image.path)}');
    final attach = await _run(
      '/usr/bin/hdiutil',
      [
        'attach',
        image.path,
        '-nobrowse',
        '-readonly',
        '-noverify',
        '-noautoopen',
        '-mountpoint',
        mount.path,
      ],
      stdin: 'Y\n',
      timeout: const Duration(minutes: 5),
    );
    if (attach.exitCode != 0) {
      try {
        await mount.delete();
      } catch (_) {}
      throw UpdateInstallException(
        'The downloaded disk image could not be opened'
        '${_detail(attach.stderr)}.',
      );
    }
    try {
      final source = await _pickBundle(mount, identity);
      final destination = Directory(
        '${stagingDir.path}/${_basename(source.path)}',
      );
      log('copying ${_basename(source.path)} out of the disk image');
      final copy = await _run('/usr/bin/ditto', [
        source.path,
        destination.path,
      ]);
      if (copy.exitCode != 0) {
        throw UpdateInstallException(
          'Could not copy the app out of the disk image${_detail(copy.stderr)}.',
        );
      }
      return destination;
    } finally {
      await _detach(mount);
      try {
        await mount.delete();
      } catch (_) {}
    }
  }

  Future<Directory> _appFromZip(
    File archive,
    Directory stagingDir,
    _Identity identity,
    void Function(String) log,
  ) async {
    final unpacked = Directory('${stagingDir.path}/unzipped');
    log('unpacking ${_basename(archive.path)}');
    // ditto, not unzip: it keeps symlinks, permissions and extended attributes
    // that a signed bundle depends on.
    final result = await _run('/usr/bin/ditto', [
      '-x',
      '-k',
      archive.path,
      unpacked.path,
    ]);
    if (result.exitCode != 0) {
      throw UpdateInstallException(
        'The downloaded archive could not be unpacked${_detail(result.stderr)}.',
      );
    }
    final source = await _pickBundle(unpacked, identity);
    final destination = Directory(
      '${stagingDir.path}/${_basename(source.path)}',
    );
    await source.rename(destination.path);
    await unpacked.delete(recursive: true);
    return destination;
  }

  Future<void> _detach(Directory mount) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final result = await _run('/usr/bin/hdiutil', [
        'detach',
        mount.path,
        if (attempt > 0) '-force',
        '-quiet',
      ], timeout: const Duration(minutes: 1));
      if (result.exitCode == 0) return;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  /// Whether [file] starts like a zip archive (`PK\x03\x04`).
  static Future<bool> _isZip(File file) async {
    final handle = await file.open();
    try {
      final head = await handle.read(4);
      return head.length == 4 &&
          head[0] == 0x50 &&
          head[1] == 0x4B &&
          head[2] == 0x03 &&
          head[3] == 0x04;
    } finally {
      await handle.close();
    }
  }

  /// The app in [root] that is this app, looked for at the top of a disk
  /// image or archive and one folder down.
  Future<Directory> _pickBundle(Directory root, _Identity identity) async {
    final bundles = <Directory>[];
    Future<void> scan(Directory dir, int depth) async {
      // Links are not followed: a disk image's "Applications" shortcut points
      // at the installed app, not at the update.
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = _basename(entity.path);
        if (name.toLowerCase().endsWith('.app')) {
          bundles.add(entity);
        } else if (depth < 1 && !name.startsWith('.') && name != '__MACOSX') {
          await scan(entity, depth + 1);
        }
      }
    }

    await scan(root, 0);
    if (bundles.isEmpty) {
      throw const UpdateInstallException(
        'The download does not contain an app.',
      );
    }
    for (final bundle in bundles) {
      if (await _plist(bundle.path, 'CFBundleIdentifier') ==
          identity.bundleId) {
        return bundle;
      }
    }
    throw UpdateInstallException(
      'The download contains ${bundles.map((b) => _basename(b.path)).join(', ')}, '
      'not this app.',
    );
  }

  // ── Checking it ──────────────────────────────────────────────────────────

  Future<ReleaseVersion> _verify(
    Directory app,
    _Identity identity,
    ReleaseVersion running,
  ) async {
    final executable = await _plist(app.path, 'CFBundleExecutable');
    if (executable == null ||
        !await File('${app.path}/Contents/MacOS/$executable').exists()) {
      throw const UpdateInstallException(
        'The downloaded app has no executable.',
      );
    }
    final version = ReleaseVersion.fromParts(
      await _plist(app.path, 'CFBundleShortVersionString') ?? '',
      await _plist(app.path, 'CFBundleVersion'),
    );
    if (version == null) {
      throw const UpdateInstallException(
        'Could not read the version of the downloaded app.',
      );
    }
    if (!version.isNewerThan(running)) {
      throw UpdateNotNewerException(
        'The downloaded app is version $version, which is not newer than the '
        'running $running.',
      );
    }

    final signature = await _run('/usr/bin/codesign', [
      '--verify',
      '--deep',
      '--strict',
      app.path,
    ]);
    if (signature.exitCode != 0) {
      throw UpdateInstallException(
        'The downloaded app failed code-signature verification'
        '${_detail(signature.stderr)}.',
      );
    }
    // An app signed by a developer may only be replaced by one signed by the
    // same developer. (An ad-hoc or unsigned app has no team to hold to.)
    final team = await _teamIdentifier(app.path);
    if (identity.team != null && team != identity.team) {
      throw UpdateInstallException(
        'The downloaded app is signed by ${team ?? 'no team'}, not by the '
        'developer of the running app (${identity.team}).',
      );
    }
    return version;
  }

  Future<_Identity> _runningIdentity() async {
    final bundle = bundlePath;
    if (bundle == null) {
      throw const UpdateInstallException(
        'Avdok is not running from an app bundle.',
      );
    }
    final id = await _plist(bundle, 'CFBundleIdentifier');
    if (id == null) {
      throw const UpdateInstallException(
        'Could not read the identity of the running app.',
      );
    }
    return _Identity(id, await _teamIdentifier(bundle));
  }

  Future<String?> _plist(String bundle, String key) async {
    final result = await _run('/usr/bin/plutil', [
      '-extract',
      key,
      'raw',
      '-o',
      '-',
      '$bundle/Contents/Info.plist',
    ], timeout: const Duration(seconds: 30));
    if (result.exitCode != 0) return null;
    final value = result.stdout.trim();
    return value.isEmpty ? null : value;
  }

  Future<String?> _teamIdentifier(String bundle) async {
    // `codesign -d` reports on stderr.
    final result = await _run('/usr/bin/codesign', [
      '-dv',
      '--verbose=2',
      bundle,
    ], timeout: const Duration(minutes: 2));
    final match = RegExp(
      r'^TeamIdentifier=(.+)$',
      multiLine: true,
    ).firstMatch(result.stderr);
    final team = match?.group(1)?.trim();
    return team == null || team == 'not set' ? null : team;
  }

  static String _basename(String path) => path.split('/').last;

  static String _detail(String stderr) {
    final line = firstLine(stderr);
    return line.isEmpty ? '' : ' ($line)';
  }
}

class _Identity {
  const _Identity(this.bundleId, this.team);
  final String bundleId;
  final String? team;
}
