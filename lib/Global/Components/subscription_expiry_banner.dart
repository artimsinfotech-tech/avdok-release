import 'dart:async';

import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:avdok/Global/functions/ist_time.dart';
import 'package:avdok/models/firm_model.dart';
import 'package:avdok/models/subscription_model.dart';
import 'package:avdok/models/user_model.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/plan_access.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/all_pages_and_component_tree/Settings/Web/settings_web.dart';
import 'package:avdok/all_pages_and_component_tree/Settings/Common/expired_plan_dialog.dart';
import 'package:avdok/all_pages_and_component_tree/Settings/Common/trial_plan_picker_dialog.dart';

/// App-wide plan gate, mounted above every page (main.dart):
///
/// * no plan yet           -> non-dismissable trial plan picker
/// * on the free trial     -> banner "Free trial ends in 5 days" for everyone
/// * paid, <= 5 days left  -> renewal warning banner (admins)
/// * trial over / expired  -> non-dismissable expired dialog
///
/// Re-checks every 30 seconds so the trial ending while the app is open is
/// picked up without a restart. Nothing is decided from a cached firm row
/// until the server's copy has been read (see Globals.firmConfirmedByServer).
class SubscriptionExpiryBanner extends StatefulWidget {
  final Widget child;

  const SubscriptionExpiryBanner({super.key, required this.child});

  @override
  State<SubscriptionExpiryBanner> createState() =>
      _SubscriptionExpiryBannerState();
}

class _SubscriptionExpiryBannerState extends State<SubscriptionExpiryBanner> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    // The trial countdown uses the remote-corrected clock.
    unawaited(IstTime.sync());
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _openDialog(void Function(BuildContext) show) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navContext = ToastService.navigatorKey.currentContext;
      if (navContext != null && navContext.mounted) show(navContext);
    });
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    return ValueListenableBuilder<bool>(
      valueListenable: Globals.internet,
      builder: (context, isOnline, _) {
        if (!isOnline) return child;

        return ValueListenableBuilder<bool>(
          valueListenable: Globals.firmConfirmedByServer,
          builder: (context, confirmed, _) => ValueListenableBuilder<FirmModel?>(
            valueListenable: Globals.firmDetailsListenable,
            builder: (context, firm, _) {
              if (firm == null) return child;
              final state = PlanAccess.stateOf(firm);

              switch (state) {
                case PlanState.needsTrialPlan:
                  // Needs a signed-in user: the picker checks the admin flag.
                  if (confirmed && Globals.userDetails != null) {
                    _openDialog(showTrialPlanPickerDialog);
                  }
                  return child;
                case PlanState.trialEnded:
                case PlanState.expired:
                  // The cached firm row from a previous session may predate a
                  // renewal; wait for the server's copy before blocking.
                  if (confirmed) _openDialog(showExpiredPlanDialog);
                  return child;
                case PlanState.trial:
                  return _trialBanner(context, firm);
                case PlanState.active:
                  return _renewalBanner(context, firm);
              }
            },
          ),
        );
      },
    );
  }

  Widget _trialBanner(BuildContext context, FirmModel firm) {
    final left = PlanAccess.remaining(firm) ?? Duration.zero;
    final urgent = left < const Duration(days: 1);
    return ValueListenableBuilder<SubscriptionModel?>(
      valueListenable: Globals.subscriptionDetailsListenable,
      builder: (context, plan, _) => ValueListenableBuilder<UserModel?>(
        valueListenable: Globals.userDetailsListenable,
        builder: (context, user, _) {
          final isAdmin = user?.admin == true || user?.adminAdvocate == true;
          final planName = plan?.subscriptionName;
          final message =
              '${planName != null ? '$planName free trial' : 'Your free trial'} '
              'ends in ${PlanAccess.formatRemaining(left)}';
          return _bannerFrame(
            context,
            color: urgent ? Colors.deepOrange : const Color(0xFF5C6BC0),
            icon: Icons.workspace_premium_rounded,
            message: message,
            showSubscribe: isAdmin,
          );
        },
      ),
    );
  }

  Widget _renewalBanner(BuildContext context, FirmModel firm) {
    final paidUpto = firm.paidUptoDate!;
    final today = IstTime.today;
    final daysUntilExpiry = DateTime(
      paidUpto.year,
      paidUpto.month,
      paidUpto.day,
    ).difference(today).inDays;
    if (daysUntilExpiry > 5) return widget.child;

    return ValueListenableBuilder<UserModel?>(
      valueListenable: Globals.userDetailsListenable,
      builder: (context, user, _) {
        final isAdmin = user?.admin == true || user?.adminAdvocate == true;
        if (!isAdmin) return widget.child;
        final message = switch (daysUntilExpiry) {
          <= 0 => 'Your plan will expire today',
          1 => 'Your plan will expire tomorrow',
          _ => 'Your plan will expire in $daysUntilExpiry days',
        };
        return _bannerFrame(
          context,
          color: Colors.orangeAccent,
          icon: Icons.warning_amber_rounded,
          message: message,
          showSubscribe: true,
        );
      },
    );
  }

  Widget _bannerFrame(
    BuildContext context, {
    required Color color,
    required IconData icon,
    required String message,
    required bool showSubscribe,
  }) {
    final topPadding = MediaQuery.of(context).padding.top;
    // Payments live in the desktop apps and on the web only.
    final canSubscribeHere =
        showSubscribe &&
        (kIsWeb ||
            defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux);

    return Column(
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          height: topPadding + 50,
          padding: EdgeInsets.only(top: topPadding, left: 12, right: 12),
          curve: Curves.easeInOut,
          color: color,
          child: Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    message,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                if (canSubscribeHere) ...[
                  const SizedBox(width: 12),
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () {
                        final navContext =
                            ToastService.navigatorKey.currentContext;
                        if (navContext != null && navContext.mounted) {
                          showSettingsWebDialog(
                            navContext,
                            initialTab: 'Subscription',
                          );
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.4),
                          ),
                        ),
                        child: const Text(
                          'Subscribe Now',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}
