import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:avdok/models/user_model.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/models/subscription_model.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import '../Global/Constants/tab_bar_values.dart';
import '../database/database.dart';

/// Top-level ValueNotifier for tracking selected sidebar tab.
ValueNotifier<String> selectedTabId = ValueNotifier<String>(
  tabBarValues.first.id,
);

/// Top-level ValueNotifier for tracking last read notification time.
ValueNotifier<DateTime?> lastNotificationReadAt = ValueNotifier<DateTime?>(
  null,
);

/// Top-level ValueNotifier to signal opening add district drawer.
ValueNotifier<bool> openAddDistrictDrawer = ValueNotifier<bool>(false);

/// Top-level ValueNotifier to signal opening add task type drawer.

/// Progress data for the initial sync download loader.
///
/// [completed] and [total] are **byte counts** across all tables combined:
///   - [completed] = bytes downloaded so far (sum of all table response sizes)
///   - [total]     = expected total bytes, measured during the PREVIOUS sync.
///                   On the very first sync there is no history, so [total] is
///                   0 meaning "unknown" — never a fabricated estimate.
///
/// The progress bar's fill is `bytes / total` once a real total is known, and
/// falls back to the table counter when it isn't. It's capped at 99% while the
/// sync is in-flight and snapped to 100% the moment [done] is set to true.
class SyncProgress {
  /// Number of tables whose Supabase fetch has finished.
  final int completed;

  /// Total number of tables that will be synced.
  final int totalTables;

  /// Cumulative bytes downloaded so far.
  final int bytes;

  /// Expected total bytes for the whole sync, measured on the previous sync.
  /// Grown lazily if the actual download exceeds it. 0 means "not known yet"
  /// (first-ever sync) — see [hasTotal].
  final int total;

  /// True once every table is finished — the progress fraction snaps to 1.0.
  final bool done;

  final DateTime startedAt;

  SyncProgress({
    this.completed = 0,
    this.totalTables = 0,
    this.total = 0,
    this.bytes = 0,
    this.done = false,
    DateTime? startedAt,
  }) : startedAt = startedAt ?? DateTime.fromMillisecondsSinceEpoch(0);

  /// Whether we have a real, measured byte target to compare against.
  ///
  /// False on the very first sync (nothing has ever been measured), in which
  /// case the UI must NOT render an `X / Y MB` figure — there is no Y.
  bool get hasTotal => total > 0;

  /// Fraction of the total data downloaded.
  ///
  /// We blend two signals so progress is monotonic and smooth:
  ///   • `bytes / total` — granular but only updates when each table fetch
  ///     resolves, so it stalls between fetches.
  ///   • `completed / totalTables` — coarse but guarantees the bar keeps
  ///     advancing even when no fetch has finished in the last tick.
  ///
  /// Taking the larger of the two prevents stalls without ever moving the bar
  /// backwards. When no measured [total] exists the byte signal is meaningless,
  /// so the table counter drives on its own. The result is capped at 0.99 while
  /// the sync is in-flight; when [done] flips true the fraction snaps to 1.0.
  double get fraction {
    if (done) return 1.0;

    final tableFraction = totalTables > 0 ? completed / totalTables : 0.0;
    if (!hasTotal) return tableFraction.clamp(0.0, 0.99);

    final byteFraction = bytes / total;
    final blended = byteFraction > tableFraction ? byteFraction : tableFraction;
    return blended.clamp(0.0, 0.99);
  }

  int get percent => (fraction * 100).round().clamp(0, 100);

  SyncProgress copyWith({
    int? completed,
    int? totalTables,
    int? total,
    int? bytes,
    bool? done,
    DateTime? startedAt,
  }) {
    return SyncProgress(
      completed: completed ?? this.completed,
      totalTables: totalTables ?? this.totalTables,
      total: total ?? this.total,
      bytes: bytes ?? this.bytes,
      done: done ?? this.done,
      startedAt: startedAt ?? this.startedAt,
    );
  }

  static String formatBytes(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    if (b < 1024 * 1024 * 1024) {
      return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

/// Observable sync progress for the Loader dialog during initial sync.
ValueNotifier<SyncProgress> syncProgress = ValueNotifier<SyncProgress>(
  SyncProgress(),
);

/// True while a full (initial / re-download) sync is running. Screens that
/// summarise synced data hold back until it ends, because tables arrive one
/// after another and partial data would give wrong numbers.
final ValueNotifier<bool> fullSyncInProgress = ValueNotifier<bool>(false);

/// Non-null when a full download failed and the loader must offer a retry.
final ValueNotifier<String?> syncDownloadError = ValueNotifier<String?>(null);

/// Global state holder for user and firm data, persisted via SharedPreferences.
class Globals {
  static const String _userKey = 'userDetails';
  static const String _firmKey = 'firmDetails';
  static const String _subscriptionKey = 'subscriptionDetails';
  static const String _deviceCodeKey = 'deviceCode';

  static ValueNotifier<bool> afterlogin = ValueNotifier<bool>(false);

  /// Observable user details for widgets that should react to realtime updates.
  static final ValueNotifier<UserModel?> userDetailsListenable =
      ValueNotifier<UserModel?>(null);

  /// Observable firm details for widgets that should react to realtime updates.
  static final ValueNotifier<FirmModel?> firmDetailsListenable =
      ValueNotifier<FirmModel?>(null);

  /// Whether [firmDetails] has been read from Supabase since the app started.
  /// Until then it is only the SharedPreferences copy from the last session,
  /// which can be weeks old (a renewal made while the device was off), so
  /// nothing should declare the plan expired from it.
  static final ValueNotifier<bool> firmConfirmedByServer = ValueNotifier<bool>(
    false,
  );

  /// Observable subscription details for widgets that should react to realtime updates.
  static final ValueNotifier<SubscriptionModel?> subscriptionDetailsListenable =
      ValueNotifier<SubscriptionModel?>(null);

  /// Global real-time internet connectivity flag.
  /// Defaults to true so we don't prematurely block requests before the first check completes.
  static ValueNotifier<bool> internet = ValueNotifier<bool>(true);

  /// Checks if internet is available. If not, shows a toast and returns false.
  static bool checkInternetWithToast() {
    if (!internet.value) {
      ToastService.show(
        "Action cannot be done because you don't have internet connection",
        type: ToastType.error,
      );
      return false;
    }
    return true;
  }

  static SharedPreferences? _prefs;
  static UserModel? _userDetailsCache;
  static FirmModel? _firmDetailsCache;
  static SubscriptionModel? _subscriptionDetailsCache;

  /// Initializes SharedPreferences for user, firm and settings data.
  static Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _userDetailsCache = _readUserDetailsFromPrefs();
    _firmDetailsCache = _readFirmDetailsFromPrefs();
    _subscriptionDetailsCache = _readSubscriptionDetailsFromPrefs();
    userDetailsListenable.value = _userDetailsCache;
    firmDetailsListenable.value = _firmDetailsCache;
    subscriptionDetailsListenable.value = _subscriptionDetailsCache;
    AppKeys._seedDefaults();
    DashboardCache.init();
  }

  /// Gets the current user details from SharedPreferences.
  static UserModel? _readUserDetailsFromPrefs() {
    final String? jsonString = _prefs?.getString(_userKey);
    if (jsonString != null) {
      try {
        return UserModel.fromJson(jsonDecode(jsonString));
      } catch (e) {
        debugPrint('Globals.userDetails JSON parse error: $e');
        return null;
      }
    }
    return null;
  }

  static UserModel? get userDetails => _userDetailsCache;

  /// Sets user details and persists to SharedPreferences.
  static set userDetails(UserModel? value) {
    _userDetailsCache = value;
    if (value != null) {
      _prefs?.setString(_userKey, jsonEncode(value.toJson()));
    } else {
      _prefs?.remove(_userKey);
    }
    userDetailsListenable.value = value;
  }

  /// Gets the current firm details from SharedPreferences.
  static FirmModel? _readFirmDetailsFromPrefs() {
    final String? jsonString = _prefs?.getString(_firmKey);
    if (jsonString != null) {
      try {
        return FirmModel.fromJson(jsonDecode(jsonString));
      } catch (e) {
        debugPrint('Globals.firmDetails JSON parse error: $e');
        return null;
      }
    }
    return null;
  }

  static FirmModel? get firmDetails => _firmDetailsCache;

  /// Sets firm details and persists to SharedPreferences.
  static set firmDetails(FirmModel? value) {
    _firmDetailsCache = value;
    if (value != null) {
      _prefs?.setString(_firmKey, jsonEncode(value.toJson()));
    } else {
      _prefs?.remove(_firmKey);
      firmConfirmedByServer.value = false;
    }
    firmDetailsListenable.value = value;
  }

  /// Gets the current subscription details from SharedPreferences.
  static SubscriptionModel? _readSubscriptionDetailsFromPrefs() {
    final String? jsonString = _prefs?.getString(_subscriptionKey);
    if (jsonString != null) {
      try {
        return SubscriptionModel.fromJson(jsonDecode(jsonString));
      } catch (e) {
        debugPrint('Globals.subscriptionDetails JSON parse error: $e');
        return null;
      }
    }
    return null;
  }

  static SubscriptionModel? get subscriptionDetails =>
      _subscriptionDetailsCache;

  /// Sets subscription details and persists to SharedPreferences.
  static set subscriptionDetails(SubscriptionModel? value) {
    _subscriptionDetailsCache = value;
    if (value != null) {
      _prefs?.setString(_subscriptionKey, jsonEncode(value.toJson()));
    } else {
      _prefs?.remove(_subscriptionKey);
    }
    subscriptionDetailsListenable.value = value;
  }

  // --- Persistent Settings ---

  /// Tracking if synchronization is in progress.
  static bool get syncing => _prefs?.getBool('syncing') ?? false;
  static set syncing(bool value) => _prefs?.setBool('syncing', value);

  /// Last successful synchronization time.
  static DateTime? get lastSyncedAt {
    final String? dateString = _prefs?.getString('lastSyncedAt');
    if (dateString != null) {
      return DateTime.tryParse(dateString);
    }
    return null;
  }

  static set lastSyncedAt(DateTime? value) {
    if (value != null) {
      _prefs?.setString('lastSyncedAt', value.toIso8601String());
    } else {
      _prefs?.remove('lastSyncedAt');
    }
  }

  /// Last initial download time.
  static DateTime? get lastDownloadedAt {
    final String? dateString = _prefs?.getString('lastDownloadedAt');
    if (dateString != null) {
      return DateTime.tryParse(dateString);
    }
    return null;
  }

  static set lastDownloadedAt(DateTime? value) {
    if (value != null) {
      _prefs?.setString('lastDownloadedAt', value.toIso8601String());
    } else {
      _prefs?.remove('lastDownloadedAt');
    }
  }

  /// Version of the rule that decides [lastDownloadedAt]. Older versions let
  /// realtime events advance the watermark, which could silently skip changes.
  /// A device below [currentWatermarkVersion] does one full (non-clearing)
  /// pull on its next sync to heal any such gap, then records the new version.
  static const int currentWatermarkVersion = 2;
  static int get watermarkVersion => _prefs?.getInt('watermark_version') ?? 1;
  static set watermarkVersion(int value) =>
      _prefs?.setInt('watermark_version', value);

  /// `authUserId|firmId` the local database was downloaded for, or null when
  /// it holds nothing trustworthy (never synced, wiped, or a download that did
  /// not finish). Signing in as the same user of the same firm keeps the local
  /// data and only pulls what changed; anyone else starts from an empty
  /// database.
  static String? get localDataOwner => _prefs?.getString('local_data_owner');
  static set localDataOwner(String? value) {
    if (value == null) {
      _prefs?.remove('local_data_owner');
    } else {
      _prefs?.setString('local_data_owner', value);
    }
  }

  /// Version of the partial-sync scope rules (`public.sync_scope_ids`) the
  /// local data was downloaded under. Bump [currentSyncScopeVersion] when the
  /// rules change so devices re-download under the new ones.
  static const int currentSyncScopeVersion = 1;
  static int get syncScopeVersion => _prefs?.getInt('sync_scope_version') ?? 0;
  static set syncScopeVersion(int value) =>
      _prefs?.setInt('sync_scope_version', value);

  /// The bounds (`public.sync_scope_bounds`) of the full download the local
  /// data came from: from these dates on, every row of the partly-downloaded
  /// tables is on the device. Null when unknown (treated as "nothing").
  static Map<String, dynamic>? get syncScopeBounds {
    final raw = _prefs?.getString('sync_scope_bounds');
    if (raw == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return null;
    }
  }

  static set syncScopeBounds(Map<String, dynamic>? value) {
    if (value == null) {
      _prefs?.remove('sync_scope_bounds');
    } else {
      _prefs?.setString('sync_scope_bounds', jsonEncode(value));
    }
  }

  /// Persisted twin of [afterlogin], surviving a full app restart.
  ///
  /// Web Google sign-in redirects the browser away and back, which reloads the
  /// app and resets the in-memory [afterlogin] notifier to false. By then
  /// onboarding has already wiped the local Drift tables, so the sync that runs
  /// after the redirect MUST be a full initial sync — an incremental one would
  /// only pull rows changed since `lastDownloadedAt` and leave the app empty.
  static bool get pendingInitialSync =>
      _prefs?.getBool('pending_initial_sync') ?? false;
  static set pendingInitialSync(bool value) =>
      _prefs?.setBool('pending_initial_sync', value);

  /// Persistent device identifier for FCM token syncing.
  static String? get deviceCode => _prefs?.getString(_deviceCodeKey);
  static set deviceCode(String? value) {
    if (value != null) {
      _prefs?.setString(_deviceCodeKey, value);
    } else {
      _prefs?.remove(_deviceCodeKey);
    }
  }

  /// Window size persistence for desktop platforms.
  static double? get windowWidth => _prefs?.getDouble('window_width');
  static set windowWidth(double? value) {
    if (value != null) {
      _prefs?.setDouble('window_width', value);
    } else {
      _prefs?.remove('window_width');
    }
  }

  static double? get windowHeight => _prefs?.getDouble('window_height');
  static set windowHeight(double? value) {
    if (value != null) {
      _prefs?.setDouble('window_height', value);
    } else {
      _prefs?.remove('window_height');
    }
  }

  /// Total bytes downloaded during the last successful initial sync.
  /// Used as the "total bytes" target on the next sync so the loader can show
  /// `X MB / Y MB` based on real data.
  ///
  /// Returns 0 when no sync has ever completed. 0 means "unknown" — callers
  /// must not substitute a guessed size, or the loader ends up showing a total
  /// it never measured (e.g. `0.3 MB / 20.0 MB` on first login).
  static int get lastSyncTotalBytes =>
      _prefs?.getInt('last_sync_total_bytes') ?? 0;
  static set lastSyncTotalBytes(int value) {
    if (value > 0) {
      _prefs?.setInt('last_sync_total_bytes', value);
    }
  }
}

/// Securely persisted API keys, XOR-encrypted with a SHA-256 derived keystream.
///
/// Keys are stored in SharedPreferences as base64-encoded ciphertext.
/// They are never stored or transmitted as plain text.
///
/// Usage:
///   AppKeys.googleMapsApiKey          // read (decrypted)
///   AppKeys.googleMapsApiKey = 'KEY'; // write (encrypts + persists)
class AppKeys {
  static SharedPreferences? get _prefs => Globals._prefs;

  // Compile-time seed — change this to rotate the keystream.
  static const _seed = 'avdok.artim.keystream.v1';

  static const _googleMapsKey = 'ak_google_maps';

  // Pre-seeded default (set during Globals.init if prefs has no value yet).
  static const _googleMapsDefault = '__QODART_SECRET_d60f194d422d5905__';

  static Uint8List _keystream(int length) {
    final digest = sha256.convert(utf8.encode(_seed)).bytes;
    final ks = Uint8List(length);
    for (var i = 0; i < length; i++) {
      ks[i] = digest[i % digest.length];
    }
    return ks;
  }

  static String _encrypt(String value) {
    final plain = utf8.encode(value);
    final ks = _keystream(plain.length);
    final cipher = Uint8List(plain.length);
    for (var i = 0; i < plain.length; i++) {
      cipher[i] = plain[i] ^ ks[i];
    }
    return base64.encode(cipher);
  }

  static String _decrypt(String stored) {
    final cipher = base64.decode(stored);
    final ks = _keystream(cipher.length);
    final plain = Uint8List(cipher.length);
    for (var i = 0; i < cipher.length; i++) {
      plain[i] = cipher[i] ^ ks[i];
    }
    return utf8.decode(plain);
  }

  static String get googleMapsApiKey {
    final stored = _prefs?.getString(_googleMapsKey);
    if (stored == null || stored.isEmpty) return _googleMapsDefault;
    try {
      return _decrypt(stored);
    } catch (_) {
      return _googleMapsDefault;
    }
  }

  static set googleMapsApiKey(String value) {
    _prefs?.setString(_googleMapsKey, _encrypt(value));
  }

  /// Writes default keys if not already persisted. Called from [Globals.init].
  static void _seedDefaults() {
    if (_prefs?.getString(_googleMapsKey) == null) {
      googleMapsApiKey = _googleMapsDefault;
    }
  }
}

/// Global dashboard cache that persists scalar values (counts, booleans)
/// via SharedPreferences and holds list data in memory as global statics.
///
/// This ensures that on app open the dashboard renders immediately with
/// the last-known values instead of showing null/0.
class DashboardCache {
  static SharedPreferences? get _prefs => Globals._prefs;

  // ── Persisted scalar values (survive app restart) ─────────────────────

  static int get ongoingCases => _prefs?.getInt('dc_ongoing') ?? 0;
  static set ongoingCases(int v) => _prefs?.setInt('dc_ongoing', v);

  static int get closedCases => _prefs?.getInt('dc_closed') ?? 0;
  static set closedCases(int v) => _prefs?.setInt('dc_closed', v);

  static int get totalCases => _prefs?.getInt('dc_total') ?? 0;
  static set totalCases(int v) => _prefs?.setInt('dc_total', v);

  static int get todayAppointments => _prefs?.getInt('dc_todayAppts') ?? 0;
  static set todayAppointments(int v) => _prefs?.setInt('dc_todayAppts', v);

  static bool get isAdmin => _prefs?.getBool('dc_isAdmin') ?? false;
  static set isAdmin(bool v) => _prefs?.setBool('dc_isAdmin', v);

  static bool get canViewTasks => _prefs?.getBool('dc_canViewTasks') ?? false;
  static set canViewTasks(bool v) => _prefs?.setBool('dc_canViewTasks', v);

  static bool get canViewHearing =>
      _prefs?.getBool('dc_canViewHearing') ?? false;
  static set canViewHearing(bool v) => _prefs?.setBool('dc_canViewHearing', v);

  static bool get canViewCalendar =>
      _prefs?.getBool('dc_canViewCalendar') ?? false;
  static set canViewCalendar(bool v) =>
      _prefs?.setBool('dc_canViewCalendar', v);

  // ── In-memory list caches (survive widget rebuild / navigation) ────────

  static List<HearingDate> nextCourtDates = [];
  static List<AppTask> tasks = [];
  static List<AssignedTask> assignedTasks = [];
  static List<AppUser> users = [];
  static List<Case> cases = [];
  static List<Client> clients = [];
  static List<Appointment> appointments = [];
  static List<AppointmentAccessData> appointmentAccessList = [];
  static Permission? taskPermission;
  // ── Persisted attendance configuration (survives app restart) ─────────
  static const _attendanceConfigKey = 'dc_attendance_config';

  /// Notifier holding the firm's attendance configuration.
  ///
  /// The value is persisted to SharedPreferences so it survives app restarts;
  /// the configuration form then populates immediately on open from the
  /// last-known value instead of waiting for a fresh sync.
  static final attendanceConfigNotifier =
      ValueNotifier<AttendanceConfiguration?>(null);
  static AttendanceConfiguration? get attendanceConfig =>
      attendanceConfigNotifier.value;
  static set attendanceConfig(AttendanceConfiguration? v) {
    if (v != null) {
      _prefs?.setString(_attendanceConfigKey, jsonEncode(v.toJson()));
    } else {
      _prefs?.remove(_attendanceConfigKey);
    }
    attendanceConfigNotifier.value = v;
  }

  // ── Persisted loan configuration (survives app restart) ────────────────
  static const _loanConfigKey = 'dc_loan_config';

  /// Notifier holding the firm's loan configuration.
  ///
  /// The value is persisted to SharedPreferences so it survives app restarts;
  /// the configuration form then populates immediately on open from the
  /// last-known value instead of waiting for a fresh sync.
  static final loanConfigNotifier = ValueNotifier<LoanConfiguration?>(null);
  static LoanConfiguration? get loanConfig => loanConfigNotifier.value;
  static set loanConfig(LoanConfiguration? v) {
    if (v != null) {
      _prefs?.setString(_loanConfigKey, jsonEncode(v.toJson()));
    } else {
      _prefs?.remove(_loanConfigKey);
    }
    loanConfigNotifier.value = v;
  }

  // ── Persisted payroll configuration (survives app restart) ─────────────
  static const _payrollConfigKey = 'dc_payroll_config';

  /// Notifier holding the firm's payroll configuration.
  ///
  /// The value is persisted to SharedPreferences so it survives app restarts;
  /// the configuration form then populates immediately on open from the
  /// last-known value instead of waiting for a fresh sync.
  static final payrollConfigNotifier = ValueNotifier<PayrollConfiguration?>(
    null,
  );
  static PayrollConfiguration? get payrollConfig => payrollConfigNotifier.value;
  static set payrollConfig(PayrollConfiguration? v) {
    if (v != null) {
      _prefs?.setString(_payrollConfigKey, jsonEncode(v.toJson()));
    } else {
      _prefs?.remove(_payrollConfigKey);
    }
    payrollConfigNotifier.value = v;
  }

  /// Loads the persisted attendance configuration into the notifier.
  ///
  /// Call after [Globals.init] so SharedPreferences is ready.
  static void init() {
    final jsonString = _prefs?.getString(_attendanceConfigKey);
    if (jsonString != null) {
      try {
        attendanceConfigNotifier.value = AttendanceConfiguration.fromJson(
          jsonDecode(jsonString),
        );
      } catch (e) {
        debugPrint('DashboardCache.attendanceConfig JSON parse error: $e');
      }
    }

    final loanJsonString = _prefs?.getString(_loanConfigKey);
    if (loanJsonString == null) return;
    try {
      loanConfigNotifier.value = LoanConfiguration.fromJson(
        jsonDecode(loanJsonString),
      );
    } catch (e) {
      debugPrint('DashboardCache.loanConfig JSON parse error: $e');
    }

    final payrollJsonString = _prefs?.getString(_payrollConfigKey);
    if (payrollJsonString == null) return;
    try {
      payrollConfigNotifier.value = PayrollConfiguration.fromJson(
        jsonDecode(payrollJsonString),
      );
    } catch (e) {
      debugPrint('DashboardCache.payrollConfig JSON parse error: $e');
    }
  }

  /// Clears all cached data (call on logout).
  static void clear() {
    _prefs?.remove('dc_ongoing');
    _prefs?.remove('dc_closed');
    _prefs?.remove('dc_total');
    _prefs?.remove('dc_todayAppts');
    _prefs?.remove('dc_isAdmin');
    _prefs?.remove('dc_canViewTasks');
    _prefs?.remove('dc_canViewHearing');
    _prefs?.remove('dc_canViewCalendar');

    nextCourtDates = [];
    tasks = [];
    assignedTasks = [];
    users = [];
    cases = [];
    clients = [];
    appointments = [];
    appointmentAccessList = [];
    taskPermission = null;
    attendanceConfig = null;
    loanConfig = null;
    payrollConfig = null;
  }
}
