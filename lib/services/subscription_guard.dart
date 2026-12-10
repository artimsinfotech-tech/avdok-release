import 'package:avdok/Global/functions/financial_year.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/database/local_to_cloud.dart' show FileUploadInfo;
import 'package:avdok/database/database.dart';
import 'package:avdok/database/sync_to_drift_and_subscribe.dart'
    show SyncOnDemand;
import 'package:avdok/models/subscription_model.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/plan_access.dart';
import 'package:drift/drift.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Central place that enforces the limits in `public.subscriptions`
/// (employees, cases, invoices/FY, expenses/FY, storage) and plan expiry.
///
/// Every `ensure…` method shows an error toast and returns `false` when the
/// action must be blocked, so call sites are just:
///
/// ```dart
/// if (!await SubscriptionGuard.ensureCanAddCase()) return;
/// ```
///
/// These checks give the user a clear message up front. The database repeats
/// the same rules in triggers (migration `…_enforce_subscription_limits.sql`),
/// so a stale local count, a second device or a direct API call can't get
/// around them.
///
/// A limit of `0` or less means "no limit", matching the existing behaviour in
/// the case import. If the plan can't be loaded at all the guard **blocks**
/// (fails closed) instead of letting everything through.
class SubscriptionGuard {
  SubscriptionGuard._();

  // ── Plan expiry ──────────────────────────────────────────────────────────

  /// True when the firm can't create anything: no trial plan picked yet, the
  /// free trial is over, or the paid plan expired (see [PlanAccess]).
  ///
  /// Until the firm row has been re-read from the server this session, the
  /// cached copy may predate a renewal, so it is not trusted to block; the
  /// database triggers still refuse writes on a truly expired plan.
  static bool get isPlanExpired {
    if (!Globals.firmConfirmedByServer.value) return false;
    final firm = Globals.firmDetails;
    return firm != null && PlanAccess.isBlocked(firm);
  }

  /// Why the firm is blocked, for messages (see [isPlanExpired]).
  static String get blockedReason => switch (PlanAccess.current) {
    PlanState.needsTrialPlan =>
      'Please choose a plan to start your free trial.',
    PlanState.trialEnded =>
      'Your free trial has ended. Please subscribe to a plan to continue.',
    _ => 'Your plan has expired. Please renew your subscription to continue.',
  };

  // ── Public checks ────────────────────────────────────────────────────────

  static Future<bool> ensureCanAddEmployee({int adding = 1}) async {
    final plan = await _gate();
    if (plan == null) return false;
    final max = plan.maxActiveEmployeeUser;
    if (max <= 0) return true;
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    final query = db.select(db.appUsers)
      ..where((t) => t.terminated.equals(false) & t.rowDeleted.equals(false));
    if (firmId != null) query.where((t) => t.firmId.equals(firmId));
    final count = (await query.get()).length;
    if (count + adding > max) {
      return _block(
        'Maximum active employee limit ($max) reached. '
        'Please upgrade your subscription.',
      );
    }
    return true;
  }

  static Future<bool> ensureCanAddCase({int adding = 1}) async {
    final plan = await _gate();
    if (plan == null) return false;
    final max = plan.maxCases;
    if (max <= 0) return true;
    // Only part of the cases is on this device (partial sync): count on the
    // server, and fall back to the local count only when offline.
    final count =
        await SyncOnDemand.serverCount('cases') ??
        await _localCount(() {
          final db = AppDatabase.instance;
          final firmId = Globals.firmDetails?.id;
          final query = db.select(db.cases)
            ..where((t) => t.rowDeleted.equals(false));
          if (firmId != null) query.where((t) => t.firmId.equals(firmId));
          return query.get();
        });
    if (count + adding > max) {
      return _block(
        'Maximum case limit ($max) reached. Please upgrade your subscription.',
      );
    }
    return true;
  }

  /// [date] is the invoice date: the limit is per financial year, so it is
  /// counted against the FY that date falls in.
  static Future<bool> ensureCanAddInvoice({
    DateTime? date,
    int adding = 1,
  }) async {
    final plan = await _gate();
    if (plan == null) return false;
    final max = plan.maxInvoice;
    if (max <= 0) return true;
    final fy = financialYearFor(date ?? DateTime.now());
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    final query = db.select(db.invoices)
      ..where(
        (t) =>
            t.rowDeleted.equals(false) &
            t.invoiceDate.isBiggerOrEqualValue(fy.start) &
            t.invoiceDate.isSmallerThanValue(fy.endExclusive),
      );
    if (firmId != null) query.where((t) => t.firmId.equals(firmId));
    final count = (await query.get()).length;
    if (count + adding > max) {
      return _block(
        'Maximum invoice limit ($max) reached for this financial year. '
        'Please upgrade your subscription.',
      );
    }
    return true;
  }

  /// [date] is the expense date (not "today"): back-dated expenses count
  /// against the financial year they belong to. [adding] lets a recurring
  /// expense that back-fills several entries be checked in one go.
  static Future<bool> ensureCanAddExpense({
    DateTime? date,
    int adding = 1,
  }) async {
    final plan = await _gate();
    if (plan == null) return false;
    final max = plan.maxExpenceRecord;
    if (max <= 0) return true;
    final fy = financialYearFor(date ?? DateTime.now());
    final db = AppDatabase.instance;
    final firmId = Globals.firmDetails?.id;
    final query = db.select(db.expenses)
      ..where(
        (t) =>
            t.rowDeleted.equals(false) &
            t.date.isBiggerOrEqualValue(fy.start) &
            t.date.isSmallerThanValue(fy.endExclusive),
      );
    if (firmId != null) query.where((t) => t.firmId.equals(firmId));
    final count = (await query.get()).length;
    if (count + adding > max) {
      return _block(
        'Maximum expense limit ($max) reached for this financial year. '
        'Please upgrade your subscription.',
      );
    }
    return true;
  }

  static Future<int> _localCount(Future<List<Object>> Function() rows) async =>
      (await rows()).length;

  /// Checks several expenses being added at once (a recurring expense that
  /// back-fills passed dates), each counted against its own financial year.
  static Future<bool> ensureCanAddExpenses(List<DateTime> dates) async {
    final perYear = <int, int>{};
    final sample = <int, DateTime>{};
    for (final d in dates) {
      final key = financialYearFor(d).start.year;
      perYear[key] = (perYear[key] ?? 0) + 1;
      sample[key] = d;
    }
    for (final key in perYear.keys) {
      if (!await ensureCanAddExpense(
        date: sample[key],
        adding: perYear[key]!,
      )) {
        return false;
      }
    }
    return true;
  }

  /// Checks that [bytes] of new uploads fit in the firm's remaining storage.
  /// Pass only the size being added (not the whole record) when editing.
  static Future<bool> ensureStorageFor(num bytes) async {
    if (bytes <= 0) return true;
    final plan = await _gate();
    if (plan == null) return false;
    final firm = Globals.firmDetails;
    final firmAllocated = firm?.allocatedStorage ?? 0;
    final allocated = firmAllocated > 0
        ? firmAllocated
        : plan.storageSize.toDouble();
    if (allocated <= 0) return true;
    final used = firm?.usedStorage ?? 0;
    final available = allocated - used;
    if (bytes > available) {
      return _block(
        'Storage limit reached. This upload needs ${formatBytes(bytes)} but '
        'only ${formatBytes(available < 0 ? 0 : available)} is left. '
        'Please upgrade your subscription or free up space.',
      );
    }
    return true;
  }

  /// Storage check for files about to be uploaded. Handles web (bytes) and
  /// native (File) uploads, counting only the newly attached files.
  static Future<bool> ensureStorageForUploads(
    Iterable<FileUploadInfo> files,
  ) async {
    num total = 0;
    for (final f in files) {
      final file = f.file;
      try {
        if (file is Uint8List) {
          total += file.lengthInBytes;
        } else if (file != null) {
          total += (await (file as dynamic).length()) as int;
        }
      } catch (_) {
        // Unreadable size: let the server-side check decide.
      }
    }
    return ensureStorageFor(total);
  }

  // ── Helpers ──────────────────────────────────────────────────────────────

  /// The organization's financial year containing [date]. [endExclusive] is
  /// the first day of the next year, so entries on the last day with a time
  /// part are still counted.
  static ({DateTime start, DateTime endExclusive}) financialYearFor(
    DateTime date,
  ) {
    final fy = FinancialYear.current;
    final startYear = fy.startYearOf(date);
    return (
      start: fy.firstDay(startYear),
      endExclusive: fy.endExclusive(startYear),
    );
  }

  static String formatBytes(num bytes) {
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    double value = bytes.toDouble();
    var i = 0;
    while (value >= 1024 && i < units.length - 1) {
      value /= 1024;
      i++;
    }
    return '${value.toStringAsFixed(i == 0 ? 0 : 1)} ${units[i]}';
  }

  /// Runs the checks every creation shares: plan not expired, plan known.
  /// Returns the plan, or null after showing the reason.
  static Future<SubscriptionModel?> _gate() async {
    if (isPlanExpired) {
      _block(blockedReason);
      return null;
    }
    final plan = await _resolvePlan();
    if (plan == null) {
      _block(
        "We couldn't verify your subscription plan. Please check your "
        'connection and try again.',
      );
      return null;
    }
    return plan;
  }

  /// The cached plan, or one fetched now if the cache is empty. Never falls
  /// back to "unlimited".
  static Future<SubscriptionModel?> _resolvePlan() async {
    final cached = Globals.subscriptionDetails;
    if (cached != null) return cached;
    final subscriptionId = Globals.firmDetails?.subscriptionId;
    if (subscriptionId == null) return null;
    try {
      final row = await Supabase.instance.client
          .from('subscriptions')
          .select()
          .eq('id', subscriptionId)
          .maybeSingle();
      if (row == null) return null;
      final plan = SubscriptionModel.fromJson(row);
      Globals.subscriptionDetails = plan;
      return plan;
    } catch (_) {
      return null;
    }
  }

  static bool _block(String message) {
    ToastService.show(message, type: ToastType.error);
    return false;
  }
}
