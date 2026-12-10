import 'package:avdok/Global/functions/ist_time.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/services/globals.dart';

/// Where a firm stands with its subscription. There is no free plan: a new
/// firm picks a plan for a 7-day free trial, then has to subscribe.
enum PlanState {
  /// No paid plan and no trial yet: the admin must pick a trial plan.
  needsTrialPlan,

  /// Inside the 7-day free trial of the plan the admin picked.
  trial,

  /// The free trial is over and nothing was bought.
  trialEnded,

  /// A paid plan that is still running.
  active,

  /// A paid plan whose `paid_upto_date` has passed.
  expired,
}

/// The one place that decides whether a firm may use the app. Same rules as
/// `app.plan_block_reason` in supabase/migrations
/// (20261108120000_enforce_subscription_limits.sql and
/// 20261207120000_free_trial_plan_selection.sql):
///
/// * `paid_upto_date` set   -> paid plan, usable through that whole IST day;
/// * else `trial_ends_at`   -> free trial, usable until that instant;
/// * neither                -> no plan yet, the trial plan must be picked.
///
/// Time comes from [IstTime.utcNow] (corrected against a remote clock), so
/// moving the device clock back doesn't stretch the trial.
class PlanAccess {
  PlanAccess._();

  static const Duration trialLength = Duration(days: 7);

  static DateTime get _now => IstTime.utcNow;

  static PlanState stateOf(FirmModel firm) =>
      stateFor(paidUptoDate: firm.paidUptoDate, trialEndsAt: firm.trialEndsAt);

  /// [stateOf] from the two plan columns themselves (e.g. as just read from
  /// the server, when the cached firm may be stale).
  static PlanState stateFor({DateTime? paidUptoDate, DateTime? trialEndsAt}) {
    final paid = paidUptoDate;
    if (paid != null) {
      return _now.isBefore(_endOfIstDay(paid))
          ? PlanState.active
          : PlanState.expired;
    }
    final trialEnd = trialEndsAt;
    if (trialEnd == null) return PlanState.needsTrialPlan;
    return _now.isBefore(trialEnd) ? PlanState.trial : PlanState.trialEnded;
  }

  /// State of the signed-in firm, or null when there is no firm yet.
  static PlanState? get current {
    final firm = Globals.firmDetails;
    return firm == null ? null : stateOf(firm);
  }

  /// The firm has never paid: it is choosing, on, or past its free trial.
  static bool isTrialFirm(FirmModel? firm) =>
      firm != null && firm.paidUptoDate == null;

  static bool isOnTrial(FirmModel? firm) =>
      firm != null && stateOf(firm) == PlanState.trial;

  /// True when the firm can't create anything: no plan picked, trial over or
  /// paid plan expired.
  static bool isBlocked(FirmModel firm) => isBlockedState(stateOf(firm));

  static bool isBlockedState(PlanState state) => switch (state) {
    PlanState.trial || PlanState.active => false,
    _ => true,
  };

  /// The instant access ends, or null before a trial plan has been picked.
  static DateTime? accessEndsAt(FirmModel firm) {
    final paid = firm.paidUptoDate;
    if (paid != null) return _endOfIstDay(paid);
    return firm.trialEndsAt;
  }

  /// Time left until access ends (zero once it has ended).
  static Duration? remaining(FirmModel firm) {
    final end = accessEndsAt(firm);
    if (end == null) return null;
    final left = end.difference(_now);
    return left.isNegative ? Duration.zero : left;
  }

  /// "5 days", "1 day", "3 hours", "12 minutes".
  static String formatRemaining(Duration left) {
    String unit(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
    final minutes = left.inMinutes;
    if (minutes >= 24 * 60) {
      final days = (minutes / (24 * 60)).round();
      return unit(days < 1 ? 1 : days, 'day');
    }
    if (minutes >= 60) return unit((minutes / 60).ceil(), 'hour');
    return unit(minutes < 1 ? 1 : minutes, 'minute');
  }

  /// `paid_upto_date` is a plain date meaning "through that day in IST"; the
  /// plan ends at the next IST midnight. Returned as a UTC instant.
  static DateTime _endOfIstDay(DateTime date) => DateTime.utc(
    date.year,
    date.month,
    date.day + 1,
  ).subtract(IstTime.offset);
}
