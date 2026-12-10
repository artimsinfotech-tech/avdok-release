import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show AppExitType;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import 'app_update_files.dart';
import 'macos_update_installer.dart';
import 'microsoft_store.dart';
import 'release_feed.dart';
import 'release_version.dart';
import 'update_downloader.dart';
import 'web_update_stub.dart'
    if (dart.library.js_interop) 'web_update_web.dart'
    as web_update;

/// What the update banner and Settings → App Info show.
enum AppUpdatePhase {
  /// Not looked yet, or this platform has no updater (Android / iOS / Linux).
  idle,
  checking,
  upToDate,

  /// A newer build is published (web: deployed) and waits for the user.
  available,

  /// macOS: the new version is being downloaded ([AppUpdateStatus.progress]).
  downloading,

  /// macOS, copy that cannot replace itself (a build folder, a read-only
  /// install): the installer was saved and opened ([AppUpdateStatus.filePath]).
  downloaded,

  /// macOS: the download is being opened and checked, and the new version set
  /// up beside the running app, which keeps running.
  installing,

  /// macOS: the new version is installed and waits; a restart applies it. If
  /// the user just quits instead, it is applied as the app exits.
  ready,

  /// macOS: the restart was confirmed and the app is on its way out.
  restarting,

  /// The last check or download failed ([AppUpdateStatus.message]).
  error,
}

@immutable
class AppUpdateStatus {
  const AppUpdateStatus(
    this.phase, {
    this.latest,
    this.progress,
    this.message,
    this.filePath,
  });

  static const idle = AppUpdateStatus(AppUpdatePhase.idle);

  final AppUpdatePhase phase;

  /// The newer version on offer, when there is one.
  final ReleaseVersion? latest;

  /// Download progress 0..1, or null while the size is unknown.
  final double? progress;
  final String? message;
  final String? filePath;

  bool get hasUpdate =>
      latest != null &&
      (phase == AppUpdatePhase.available ||
          phase == AppUpdatePhase.downloading ||
          phase == AppUpdatePhase.downloaded ||
          phase == AppUpdatePhase.installing ||
          phase == AppUpdatePhase.ready ||
          phase == AppUpdatePhase.restarting ||
          phase == AppUpdatePhase.error);

  /// Work is under way that the update button must not interrupt.
  bool get busy =>
      phase == AppUpdatePhase.downloading ||
      phase == AppUpdatePhase.installing ||
      phase == AppUpdatePhase.restarting;
}

/// Keeps Avdok up to date on web, macOS and Windows — the same design as
/// Qodart's updater, reading the same `downloads` table shape.
///
/// **Checking.** Shortly after launch, whenever a `downloads` / `changelog`
/// row changes (Supabase realtime, so a release published in the workspace is
/// noticed within seconds), every so often as a safety net, and on web
/// whenever the tab becomes visible again.
///
///  * **Web** compares the build it booted with against the `version.json`
///    the server serves now. A new deploy shows the banner; **Refresh** does
///    a hard reload (service workers, Cache Storage and HTTP-cached app files
///    are dropped first) so the new build actually loads.
///  * **macOS** compares with the highest live `macos_download_link` version
///    and updates itself in place, the way Qodart does. **Download** fetches
///    the .dmg in the background (the card can be hidden meanwhile), opens it,
///    verifies the app inside (same bundle id, newer, valid signature, same
///    developer) and stages it beside the app. Then the card offers
///    **Restart** or **Later**. A helper script started at that moment waits
///    for Avdok to quit, swaps the new bundle over the old one and reopens it
///    if Restart was used; if the user simply quits and reopens later, the
///    swap happens as the app exits, and a launch that finds an update still
///    waiting applies it first. A copy that cannot replace itself (running
///    from a build folder, read-only install, debug build) falls back to
///    saving the .dmg in Downloads and opening it. An App Store link is
///    opened instead.
///  * **Windows** compares with the highest live `windows_download_link`
///    version and **Update** opens the Microsoft Store on the product.
///
/// Nothing here may disturb the user: failures are logged and leave the app
/// as it was.
class AppUpdateService {
  AppUpdateService._();

  static final AppUpdateService instance = AppUpdateService._();

  final ReleaseFeed _feed = ReleaseFeed();

  final ValueNotifier<AppUpdateStatus> status = ValueNotifier(
    AppUpdateStatus.idle,
  );

  /// When the published release was last read successfully.
  final ValueNotifier<DateTime?> lastChecked = ValueNotifier(null);

  /// The banner is shown while this is true: an update is on offer and the
  /// user has not pressed "Later" for that version.
  final ValueNotifier<bool> bannerVisible = ValueNotifier(false);

  /// Ticks when the changelog changes, so an open "What's new" list re-reads.
  final ValueNotifier<int> changelogRevision = ValueNotifier(0);

  /// Only a release build replaces itself; a debug build runs from the
  /// developer's build folder. Opt in with `--dart-define=AVDOK_UPDATES_IN_DEBUG=true`.
  static const bool _updatesInDebug = bool.fromEnvironment(
    'AVDOK_UPDATES_IN_DEBUG',
  );

  /// A launch hands the same update to the helper at most this many times.
  static const int kMaxApplyAttempts = 2;

  // In-place macOS updating (see the class comment).
  MacosUpdateInstaller? _mac;
  // Late: built on first use (macOS only). Reading the home folder at
  // construction crashed the web app at startup (`Platform.environment` does
  // not exist on web), leaving a white page.
  late final AppUpdatePaths _paths = AppUpdatePaths.forCurrentUser();
  late final UpdateStore _store = UpdateStore(_paths);
  PendingUpdate? _pending;

  /// True once this copy is known to be able to replace itself.
  bool _selfInstall = false;
  String? _armedToken;
  bool _restarting = false;
  int _generation = 0;

  ReleaseVersion? _running;
  String _runningLabel = '';
  ReleaseDownload? _offered;
  String? _dismissedKey;
  bool _started = false;
  bool _checking = false;
  bool _recheck = false;
  Timer? _checkTimer;
  Timer? _safetyTimer;
  Future<void>? _selfInstallSetup;
  _ResumeObserver? _lifecycle;

  /// While an installed update waits for a restart, the card comes back this
  /// often (after "Later", or a "Hide" that was never answered).
  static const Duration kRestartReminder = Duration(hours: 1);
  Timer? _reminderTimer;
  StreamSubscription<void>? _releaseWatch;
  http.Client? _download;

  static bool get isSupported =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows;

  static bool get _isMac =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;
  static bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// The running version as shown to people (`0.1.42`).
  String get runningLabel => _runningLabel;

  /// Label of the banner / settings button for this platform.
  String get actionLabel {
    if (kIsWeb) return 'Refresh';
    if (_isWindows) return 'Update';
    final link = _offered?.link;
    if (link != null && _isAppleStore(link)) return 'Update';
    if (_replacesItself) {
      return status.value.phase == AppUpdatePhase.ready
          ? 'Restart'
          : 'Download';
    }
    return status.value.phase == AppUpdatePhase.downloaded
        ? 'Open installer'
        : 'Download';
  }

  // ── Starting up ──────────────────────────────────────────────────────

  /// Call once after Supabase is initialised. Safe on every platform.
  Future<void> start() async {
    if (_started || !isSupported) return;
    _started = true;
    try {
      _running = await _loadRunning();
    } catch (e) {
      debugPrint('AppUpdate: could not read the running version: $e');
    }
    // Watching must not wait for the macOS in-place setup (file probes, a
    // saved update, the helper): if that is slow the live feed and the safety
    // timer would never start. A check waits for the setup instead.
    if (_isMac && (kReleaseMode || _updatesInDebug)) {
      _selfInstallSetup = _startSelfInstall();
    }
    _releaseWatch = _feed.watchReleases().listen((_) {
      changelogRevision.value++;
      _requestCheck();
    }, onError: (Object e) => debugPrint('AppUpdate: live updates: $e'));
    _safetyTimer = Timer.periodic(
      kIsWeb ? const Duration(minutes: 5) : const Duration(minutes: 10),
      (_) => _requestCheck(after: Duration.zero),
    );
    if (kIsWeb) {
      web_update.onPageVisible(() => _requestCheck(after: Duration.zero));
    } else {
      // A desktop app that sat in the background (macOS App Nap throttles it
      // and drops the live connection) checks again as soon as it is used.
      _lifecycle = _ResumeObserver(
        () => _requestCheck(after: const Duration(seconds: 1)),
      );
      WidgetsBinding.instance.addObserver(_lifecycle!);
    }
    _requestCheck(after: const Duration(seconds: 4));
  }

  void dispose() {
    _generation++;
    _checkTimer?.cancel();
    _safetyTimer?.cancel();
    _reminderTimer?.cancel();
    _releaseWatch?.cancel();
    final lifecycle = _lifecycle;
    if (lifecycle != null) WidgetsBinding.instance.removeObserver(lifecycle);
    _lifecycle = null;
    _download?.close();
  }

  Future<ReleaseVersion?> _loadRunning() async {
    // On web, PackageInfo re-reads version.json from the server on every
    // call, so the first read (made right after the page loaded) is the build
    // this tab is running; later reads are compared against it.
    if (kIsWeb) {
      final served = await _fetchServedWebVersion();
      if (served != null) {
        _runningLabel = _label(served);
        return served;
      }
    }
    final info = await PackageInfo.fromPlatform();
    final version = ReleaseVersion.fromParts(info.version, info.buildNumber);
    _runningLabel = version == null ? info.version : _label(version);
    return version;
  }

  /// Version only: the build number is internal and not shown to people.
  static String _label(ReleaseVersion v) => v.name;

  // ── Checking ─────────────────────────────────────────────────────────

  /// Waits a moment before checking: a release is often edited in two steps
  /// (the version, then the link), so a burst becomes one read.
  void _requestCheck({Duration after = const Duration(seconds: 2)}) {
    _checkTimer?.cancel();
    _checkTimer = Timer(after, () => unawaited(checkNow()));
  }

  /// Reads the published release now. Returns the resulting status; never
  /// throws. [manual] shows the "checking" state (the settings button).
  Future<AppUpdateStatus> checkNow({bool manual = false}) async {
    if (!isSupported) return status.value;
    if (_checking) {
      _recheck = true;
      return status.value;
    }
    // A download in progress or a saved installer is left alone.
    final phase = status.value.phase;
    if (status.value.busy) return status.value;

    _checking = true;
    // The macOS in-place setup (a saved update from an earlier run) comes
    // first; a slow setup never blocks a check for more than a moment.
    final setup = _selfInstallSetup;
    if (setup != null) {
      try {
        await setup.timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
    if (manual) {
      // Asking again is a request to be shown the update: an earlier "Later"
      // no longer hides the banner.
      _dismissedKey = null;
      // A saved or installed update keeps its state (and its "open" /
      // "restart" action) while the check runs; _offerNative leaves it alone
      // for the same build.
      if (phase != AppUpdatePhase.downloaded && phase != AppUpdatePhase.ready) {
        _set(const AppUpdateStatus(AppUpdatePhase.checking));
      }
    }
    try {
      _running ??= await _loadRunning();
      final running = _running;
      if (kIsWeb) {
        final served = await _fetchServedWebVersion();
        lastChecked.value = DateTime.now();
        if (served != null && running != null && served.isNewerThan(running)) {
          _offerWeb(served);
        } else {
          _setUpToDate();
        }
      } else {
        final latest = await _feed.fetchLatestDownload(
          _isMac ? 'macos' : 'windows',
        );
        lastChecked.value = DateTime.now();
        if (latest != null &&
            running != null &&
            latest.version.isNewerThan(running)) {
          _offerNative(latest);
        } else {
          _offered = null;
          // Nothing newer is published (or the row was withdrawn): whatever
          // was prepared for it is obsolete.
          final stale = _pending;
          if (stale != null) {
            _discardPending(stale, 'no newer release is published');
          }
          _setUpToDate();
        }
      }
    } catch (e) {
      debugPrint('AppUpdate: check failed: $e');
      if (manual || status.value.phase == AppUpdatePhase.checking) {
        _set(
          AppUpdateStatus(
            AppUpdatePhase.error,
            latest: _offered?.version,
            message: 'Could not check for updates. Check your connection.',
          ),
        );
      }
    } finally {
      _checking = false;
    }
    if (_recheck) {
      _recheck = false;
      _requestCheck();
    }
    return status.value;
  }

  void _offerWeb(ReleaseVersion served) {
    final current = status.value;
    if (current.phase == AppUpdatePhase.available && current.latest == served) {
      return;
    }
    _offered = ReleaseDownload(
      version: served,
      link: Uri.base,
      platform: 'Web',
    );
    _set(AppUpdateStatus(AppUpdatePhase.available, latest: served));
  }

  void _offerNative(ReleaseDownload latest) {
    final current = status.value;
    final pending = _pending;
    if (pending != null) {
      if (pending.version == latest.version &&
          pending.targetPath == _mac?.targetPath) {
        // The published build is the one already installed beside the app.
        _offered = latest;
        if (current.phase != AppUpdatePhase.ready) {
          _set(AppUpdateStatus(AppUpdatePhase.ready, latest: pending.version));
          unawaited(_armHelper());
        }
        return;
      }
      // A different (newer) build was published since: what was prepared is
      // out of date.
      _discardPending(pending, 'a different build is published');
    }
    // The same build already downloaded / being offered: keep that state.
    if (_offered?.key == latest.key &&
        (current.phase == AppUpdatePhase.available ||
            current.phase == AppUpdatePhase.downloaded)) {
      return;
    }
    _offered = latest;
    _set(AppUpdateStatus(AppUpdatePhase.available, latest: latest.version));
  }

  void _setUpToDate() {
    _set(const AppUpdateStatus(AppUpdatePhase.upToDate));
  }

  /// The version the web server serves now, from `version.json` (written by
  /// `flutter build web`), past every cache.
  Future<ReleaseVersion?> _fetchServedWebVersion() async {
    try {
      final uri = Uri.base
          .resolve('version.json')
          .replace(
            queryParameters: {'t': '${DateTime.now().millisecondsSinceEpoch}'},
          );
      final response = await http
          .get(uri, headers: const {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body);
      if (body is! Map) return null;
      return ReleaseVersion.fromParts(
        body['version']?.toString() ?? '',
        body['build_number']?.toString(),
      );
    } catch (e) {
      debugPrint('AppUpdate: version.json unavailable: $e');
      return null;
    }
  }

  // ── Acting ───────────────────────────────────────────────────────────

  /// "Later": hides the banner for this version until the next launch (web:
  /// until a newer deploy). Settings still offers it.
  void dismiss() {
    _dismissedKey = _currentKey;
    _syncBanner();
  }

  /// The banner / settings action for this platform.
  Future<void> applyUpdate() async {
    final offered = _offered;
    if (kIsWeb) {
      await web_update.hardReload();
      return;
    }
    if (_replacesItself) {
      if (status.value.phase == AppUpdatePhase.ready) {
        await restartToUpdate();
      } else if (offered != null && !status.value.busy) {
        await _downloadAndInstall(offered);
      }
      return;
    }
    if (offered == null) return;
    if (_isWindows) {
      await _openWindowsStore(offered.link);
      return;
    }
    if (_isMac) {
      if (_isAppleStore(offered.link)) {
        await _launch(offered.link);
        return;
      }
      final saved = status.value.filePath;
      if (status.value.phase == AppUpdatePhase.downloaded && saved != null) {
        if (!await _openInstaller(saved)) {
          _set(
            AppUpdateStatus(
              AppUpdatePhase.downloaded,
              latest: status.value.latest,
              filePath: saved,
              message: 'Open $saved to install.',
            ),
          );
        }
        return;
      }
      await _downloadMacInstaller(offered);
    }
  }

  Future<void> _openWindowsStore(Uri link) async {
    final store = microsoftStoreUri(link.toString());
    var opened = false;
    if (store != null) opened = await _launch(Uri.parse(store));
    // Not a Store product (or the Store app is missing): open the link itself.
    if (!opened) opened = await _launch(link);
    if (!opened) {
      _set(
        AppUpdateStatus(
          AppUpdatePhase.error,
          latest: _offered?.version,
          message: 'Could not open the Microsoft Store.',
        ),
      );
    }
  }

  static bool _isAppleStore(Uri link) =>
      link.scheme == 'macappstore' ||
      link.host.toLowerCase() == 'apps.apple.com';

  Future<bool> _launch(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('AppUpdate: could not open $uri: $e');
      return false;
    }
  }

  /// Saves the installer to Downloads (`<name>.part` while in flight), then
  /// opens it so Finder mounts the disk image.
  Future<void> _downloadMacInstaller(ReleaseDownload offered) async {
    final version = offered.version;
    _set(AppUpdateStatus(AppUpdatePhase.downloading, latest: version));
    final client = http.Client();
    _download = client;
    File? part;
    try {
      final dir =
          await getDownloadsDirectory() ?? await getTemporaryDirectory();
      final target = File(
        '${dir.path}${Platform.pathSeparator}${_installerName(offered)}',
      );
      part = File('${target.path}.part');
      if (await part.exists()) await part.delete();

      final response = await client.send(http.Request('GET', offered.link));
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final total = response.contentLength;
      var received = 0;
      var lastShown = -1;
      final sink = part.openWrite();
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (total != null && total > 0) {
            final percent = (received * 100 ~/ total).clamp(0, 100);
            if (percent != lastShown) {
              lastShown = percent;
              _set(
                AppUpdateStatus(
                  AppUpdatePhase.downloading,
                  latest: version,
                  progress: percent / 100,
                ),
              );
            }
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (received == 0) throw const HttpException('The download was empty.');
      if (await target.exists()) await target.delete();
      await part.rename(target.path);
      part = null;

      final opened = await _openInstaller(target.path);
      _set(
        AppUpdateStatus(
          AppUpdatePhase.downloaded,
          latest: version,
          filePath: target.path,
          // The installer is saved; only opening it failed. Say where it is
          // rather than calling the download a failure.
          message: opened
              ? null
              : 'Saved as ${target.path.split(Platform.pathSeparator).last} '
                    'in your Downloads folder. Open it to install.',
        ),
      );
    } catch (e) {
      debugPrint('AppUpdate: download failed: $e');
      try {
        if (part != null && await part.exists()) await part.delete();
      } catch (_) {}
      _set(
        AppUpdateStatus(
          AppUpdatePhase.error,
          latest: version,
          message: 'The download did not finish. Try again.',
        ),
      );
    } finally {
      client.close();
      if (identical(_download, client)) _download = null;
    }
  }

  /// Opens the saved installer (Finder mounts the disk image). Goes through
  /// NSWorkspace via url_launcher: the sandboxed app may not spawn
  /// `/usr/bin/open` (which open_filex does), that fails with "Operation not
  /// permitted". Never throws; false when it could not be opened.
  Future<bool> _openInstaller(String path) async {
    if (await _launch(Uri.file(path))) return true;
    // Could not open the file itself: at least show it in its folder.
    final folder = File(path).parent.path;
    return _launch(Uri.directory(folder));
  }

  static String _installerName(ReleaseDownload offered) {
    final last = offered.link.pathSegments.isEmpty
        ? ''
        : Uri.decodeComponent(offered.link.pathSegments.last);
    final safe = last.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_');
    if (RegExp(r'\.(dmg|zip|pkg)$', caseSensitive: false).hasMatch(safe)) {
      return safe;
    }
    return 'Avdok-${offered.version.name}.dmg';
  }

  // ── In-place update (macOS) ──────────────────────────────────────────

  Future<void> _startSelfInstall() async {
    try {
      final mac = MacosUpdateInstaller();
      final reason = await mac.unsupportedReason();
      if (reason != null) {
        debugPrint('AppUpdate: cannot replace itself: $reason');
        return;
      }
      _mac = mac;
      _selfInstall = true;
      // A reopen request only means something to the helper of the run that
      // wrote it. One left behind (an interrupted restart) would make the
      // next ordinary quit reopen the app.
      try {
        if (_paths.relaunchFlag.existsSync()) _paths.relaunchFlag.deleteSync();
      } catch (_) {}
      await _adoptSavedState(mac);
    } catch (e) {
      _selfInstall = false;
      debugPrint('AppUpdate: could not set up in-place updating: $e');
    }
  }

  /// Takes up what a previous run left: finishes the books on a swap that
  /// happened or failed, and offers an update that is still waiting.
  Future<void> _adoptSavedState(MacosUpdateInstaller mac) async {
    final running = _running ?? await _loadRunning();
    if (running == null) return;
    final pending = _store.load();
    final outcome = _readApplyOutcome();
    if (outcome != null) {
      try {
        _paths.applyResult.deleteSync();
      } catch (_) {}
    }
    _sweep(keep: pending);
    if (pending == null) return;

    if (!pending.version.isNewerThan(running)) {
      _log('${pending.version} is installed (running $running)');
      _deleteStaging(pending);
      _store.save(null);
      return;
    }
    if (outcome != null && outcome.token == pending.token) {
      _log(
        '${pending.version} did not take: ${outcome.status} ${outcome.message ?? ''}',
      );
      _deleteStaging(pending);
      _store.save(null);
      return;
    }
    if (pending.targetPath != mac.targetPath) return;
    if (pending.attempts >= kMaxApplyAttempts || !await mac.isIntact(pending)) {
      _discardPending(pending, 'it could not be applied or its files are gone');
      return;
    }
    _pending = pending;
    _dismissedKey = null;
    _set(AppUpdateStatus(AppUpdatePhase.ready, latest: pending.version));
    await _armHelper();
  }

  /// Hands a ready update to the helper and quits, when a previous run left
  /// one that was never swapped in (the helper that does it at quit did not
  /// get to run: a reboot, a crash, a force-quit). Call first thing in
  /// `main()`; returns true if the app is exiting.
  ///
  /// This is what makes quitting normally and reopening enough: the launch
  /// after hands over to the helper and reopens as the new version.
  Future<bool> applyPendingAtLaunch() async {
    if (!_isMac || !(kReleaseMode || _updatesInDebug)) return false;
    try {
      final pending = _store.load();
      if (pending == null) return false;
      final mac = MacosUpdateInstaller();
      if (await mac.unsupportedReason() != null) return false;
      final running = await _loadRunning();
      if (running == null || !pending.version.isNewerThan(running)) {
        return false;
      }
      if (pending.targetPath != mac.targetPath) return false;
      if (pending.attempts >= kMaxApplyAttempts) return false;
      if (!await mac.isIntact(pending)) return false;
      // A failed attempt is dealt with by start(), not tried again.
      final outcome = _readApplyOutcome();
      if (outcome != null && outcome.token == pending.token) return false;

      final attempt = pending.withAttempts(pending.attempts + 1);
      _log(
        'applying ${pending.version} before the app opens '
        '(attempt ${attempt.attempts})',
      );
      _store.save(attempt);
      _writeToken(pending.token);
      _paths.relaunchFlag.writeAsStringSync('launch');
      await mac.startHelper(attempt, appPid: pid, paths: _paths);
      exit(0);
    } catch (e) {
      _log('could not apply the pending update at launch: $e');
      return false;
    }
  }

  /// Download → open and verify → stage beside the app → offer a restart.
  /// The user pressed Download; the card may be hidden meanwhile.
  Future<void> _downloadAndInstall(ReleaseDownload offered) async {
    final mac = _mac;
    if (mac == null) return;
    if (offered.link.scheme != 'https') {
      _fail(offered.version, 'The download link must use https.');
      return;
    }
    final attempt = ++_generation;
    bool cancelled() => attempt != _generation;
    final version = offered.version;
    _offered = offered;
    _set(AppUpdateStatus(AppUpdatePhase.downloading, latest: version));

    final id = sha1
        .convert(utf8.encode(offered.key))
        .toString()
        .substring(0, 12);
    final downloadDir = Directory('${_paths.downloads.path}/$id');
    final token = _newToken();
    final stagingDir = Directory('${_paths.staged.path}/$token');
    final client = http.Client();
    _log('downloading $version from ${offered.link}');
    try {
      var lastPercent = -1;
      final download = await UpdateDownloader(client).download(
        offered.link,
        directory: downloadDir,
        isCancelled: cancelled,
        onProgress: (received, total) {
          if (total == null || total == 0) return;
          final percent = (received * 100 ~/ total).clamp(0, 100);
          if (percent == lastPercent) return;
          lastPercent = percent;
          _set(
            AppUpdateStatus(
              AppUpdatePhase.downloading,
              latest: version,
              progress: percent / 100,
            ),
          );
        },
      );
      if (cancelled()) throw const UpdateDownloadCancelled();

      _set(AppUpdateStatus(AppUpdatePhase.installing, latest: version));
      final running = await _loadRunning();
      if (running == null) {
        throw const UpdateInstallException(
          'Could not read the version of the running app.',
        );
      }
      final staged = await mac.stage(
        download,
        stagingDir: stagingDir,
        running: running,
        log: _log,
      );
      if (cancelled()) throw const UpdateDownloadCancelled();

      final previous = _pending;
      final pending = PendingUpdate(
        version: version,
        link: offered.link.toString(),
        artifactPath: staged.artifactPath,
        targetPath: mac.targetPath,
        readyAt: DateTime.now(),
        token: token,
      );
      // The token is the helper's licence to act: written first, so a helper
      // that wakes mid-way sees the new staging complete or not at all.
      _writeToken(token);
      _pending = pending;
      _store.save(pending);
      _armedToken = null;
      _deleteTree(downloadDir);
      if (previous != null) _deleteStaging(previous);
      _log('$version is installed; a restart applies it');
      // Whatever the user did with the card while it downloaded ("Hide"), the
      // finished update is announced again: Restart or Later.
      _dismissedKey = null;
      _set(AppUpdateStatus(AppUpdatePhase.ready, latest: version));
      await _armHelper();
    } on UpdateDownloadCancelled {
      _log('download of $version stopped');
      _deleteTree(stagingDir);
      _set(AppUpdateStatus(AppUpdatePhase.available, latest: version));
    } on UpdateDownloadException catch (e) {
      _log('download of $version failed: $e');
      _fail(version, 'The download did not finish. Try again.');
    } on UpdateInstallException catch (e) {
      _log('$version could not be installed: $e');
      _deleteTree(stagingDir);
      _deleteTree(downloadDir);
      _fail(version, e.message);
    } catch (e, stack) {
      _log('$version could not be installed: $e\n$stack');
      _deleteTree(stagingDir);
      _deleteTree(downloadDir);
      _fail(version, 'The update could not be installed. Try again.');
    } finally {
      client.close();
    }
  }

  void _fail(ReleaseVersion version, String message) {
    _set(
      AppUpdateStatus(AppUpdatePhase.error, latest: version, message: message),
    );
  }

  /// Starts the helper that waits for the app to quit and swaps the staged
  /// update in. Started as soon as the update is ready, so the swap happens
  /// however the app is left (Restart, ⌘Q, closing the window).
  Future<bool> _armHelper() async {
    final mac = _mac;
    final pending = _pending;
    if (mac == null || pending == null) return false;
    if (_armedToken == pending.token) return true;
    try {
      _writeToken(pending.token);
      await mac.startHelper(pending, appPid: pid, paths: _paths);
      _armedToken = pending.token;
      _log('update helper started for ${pending.version}');
      return true;
    } catch (e) {
      _log('could not start the update helper: $e');
      return false;
    }
  }

  /// Quits the app; the helper swaps the new version in and reopens Avdok.
  Future<void> restartToUpdate() async {
    final mac = _mac;
    final pending = _pending;
    if (mac == null || pending == null || _restarting) return;
    if (!await mac.isIntact(pending)) {
      _discardPending(pending, 'its files are gone');
      _fail(
        pending.version,
        'The prepared update is no longer available. Download it again.',
      );
      return;
    }
    _log('restarting to install ${pending.version}');
    _restarting = true;
    _set(AppUpdateStatus(AppUpdatePhase.restarting, latest: pending.version));
    try {
      _paths.root.createSync(recursive: true);
      // The helper reopens the app only if this exists when the app has quit.
      _paths.relaunchFlag.writeAsStringSync(DateTime.now().toIso8601String());
      // Quitting without a helper would lose the app: nothing would install
      // the update or reopen it. Better to stay open and say so.
      if (!await _armHelper()) {
        throw StateError('The update installer could not be started.');
      }
      // If the normal quit stalls, leave anyway: the helper is waiting.
      Timer(const Duration(seconds: 8), () => exit(0));
      try {
        // The window is guarded by a "Close Avdok?" confirmation; the user
        // already confirmed by pressing Restart.
        await windowManager.setPreventClose(false);
        await windowManager.destroy();
      } catch (_) {
        await ServicesBinding.instance.exitApplication(AppExitType.required);
      }
    } catch (e) {
      _log('restart failed: $e');
      _restarting = false;
      try {
        _paths.relaunchFlag.deleteSync();
      } catch (_) {}
      _set(AppUpdateStatus(AppUpdatePhase.ready, latest: pending.version));
    }
  }

  void _discardPending(PendingUpdate pending, String why) {
    _log('dropping ${pending.version}: $why');
    _deleteStaging(pending);
    // Without its token no waiting helper can act on it.
    try {
      if (_paths.helperToken.existsSync()) _paths.helperToken.deleteSync();
    } catch (_) {}
    _pending = null;
    _armedToken = null;
    _store.save(null);
  }

  void _writeToken(String token) {
    _paths.root.createSync(recursive: true);
    _paths.helperToken.writeAsStringSync(token);
  }

  /// Removes what a staging left, but only ever inside the updates folder.
  void _deleteStaging(PendingUpdate pending) {
    final staging = File(pending.artifactPath).parent;
    if (staging.path.startsWith('${_paths.staged.path}/')) _deleteTree(staging);
  }

  void _deleteTree(Directory directory) {
    try {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    } catch (e) {
      _log('could not remove ${directory.path}: $e');
    }
  }

  /// Clears out what interrupted runs left: stagings nothing refers to, and
  /// partial downloads too old to be worth resuming.
  void _sweep({PendingUpdate? keep}) {
    try {
      final keepPath = keep == null
          ? null
          : File(keep.artifactPath).parent.path;
      if (_paths.staged.existsSync()) {
        for (final entry in _paths.staged.listSync()) {
          if (entry.path != keepPath) {
            try {
              entry.deleteSync(recursive: true);
            } catch (_) {}
          }
        }
      }
      if (_paths.downloads.existsSync()) {
        final cutoff = DateTime.now().subtract(const Duration(days: 3));
        for (final entry in _paths.downloads.listSync()) {
          if (entry.statSync().modified.isBefore(cutoff)) {
            try {
              entry.deleteSync(recursive: true);
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  ({String status, String token, String? message})? _readApplyOutcome() {
    try {
      final file = _paths.applyResult;
      if (!file.existsSync()) return null;
      final parts = file.readAsStringSync().split('\n').first.trim().split('|');
      if (parts.length < 2) return null;
      return (
        status: parts[0],
        token: parts[1],
        message: parts.length > 2 ? parts.sublist(2).join('|') : null,
      );
    } catch (_) {
      return null;
    }
  }

  String _newToken() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '${Random().nextInt(0x7fffffff).toRadixString(36)}';

  void _log(String message) {
    debugPrint('AppUpdate: $message');
    if (!_selfInstall && _mac == null) return;
    try {
      _paths.root.createSync(recursive: true);
      final file = _paths.logFile;
      if (file.existsSync() && file.lengthSync() > 200 * 1024) {
        final tail = file.readAsStringSync();
        file.writeAsStringSync(tail.substring(tail.length - 100 * 1024));
      }
      file.writeAsStringSync(
        '${DateTime.now().toIso8601String()} $message\n',
        mode: FileMode.append,
      );
    } catch (_) {}
  }

  // ── State ────────────────────────────────────────────────────────────

  void _set(AppUpdateStatus next) {
    final wasReady = status.value.phase == AppUpdatePhase.ready;
    status.value = next;
    _syncBanner();
    _syncReminder(wasReady);
  }

  /// Runs the hourly restart reminder for as long as the update is ready:
  /// started when it becomes ready, stopped when it is not any more.
  void _syncReminder(bool wasReady) {
    final isReady = status.value.phase == AppUpdatePhase.ready;
    if (isReady == wasReady && (_reminderTimer != null) == isReady) return;
    _reminderTimer?.cancel();
    _reminderTimer = null;
    if (!isReady) return;
    _reminderTimer = Timer.periodic(kRestartReminder, (_) {
      if (status.value.phase != AppUpdatePhase.ready || _restarting) return;
      _log('reminding the user that ${_pending?.version} is ready');
      _dismissedKey = null;
      _syncBanner();
    });
  }

  /// Identifies the build on offer, for "Later" / "Hide".
  String? get _currentKey => _offered?.key ?? _pending?.key;

  /// macOS copy that updates itself in place (and is not offered an App Store
  /// link, which is opened instead).
  bool get _replacesItself {
    if (!_selfInstall) return false;
    final link = _offered?.link;
    return link == null || !_isAppleStore(link);
  }

  void _syncBanner() {
    final s = status.value;
    final key = _currentKey;
    bannerVisible.value = s.hasUpdate && key != null && key != _dismissedKey;
  }

  /// Published changelog entries, newest first.
  Future<List<ChangelogEntry>> fetchChangelog({
    int offset = 0,
    int limit = 10,
  }) => _feed.fetchChangelog(offset: offset, limit: limit);
}

/// Calls [onResumed] whenever the app comes back to the foreground.
class _ResumeObserver with WidgetsBindingObserver {
  _ResumeObserver(this.onResumed);

  final VoidCallback onResumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResumed();
  }
}
