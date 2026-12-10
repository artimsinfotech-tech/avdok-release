import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import 'package:avdok/models/user_model.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/plan_access.dart';
import 'subscription_list.dart';
import 'plan_gate_sign_out_button.dart';
import '../../../services/mobile_payment_gate.dart';

bool _isDialogOpen = false;

void showExpiredPlanDialog(BuildContext context) {
  if (_isDialogOpen) return;
  _isDialogOpen = true;

  showDialog(
    context: context,
    barrierDismissible: false,
    // Hide the app behind it: nothing is usable until they subscribe.
    barrierColor: planGateBarrierColor(context),
    builder: (_) => const _ExpiredPlanDialog(),
  ).then((_) => _isDialogOpen = false);
}

class _ExpiredPlanDialog extends StatefulWidget {
  const _ExpiredPlanDialog();

  @override
  State<_ExpiredPlanDialog> createState() => _ExpiredPlanDialogState();
}

class _ExpiredPlanDialogState extends State<_ExpiredPlanDialog> {
  @override
  void initState() {
    super.initState();
    Globals.firmDetailsListenable.addListener(_onFirmChanged);
  }

  @override
  void dispose() {
    Globals.firmDetailsListenable.removeListener(_onFirmChanged);
    super.dispose();
  }

  void _onFirmChanged() {
    if (!mounted) return;
    final firm = Globals.firmDetails;
    if (firm == null) return;
    if (!PlanAccess.isBlocked(firm)) Navigator.of(context).pop();
  }

  /// The firm never paid: its free trial is what ended.
  bool get _trialEnded =>
      Globals.firmDetails != null &&
      PlanAccess.stateOf(Globals.firmDetails!) == PlanState.trialEnded;

  String get _message {
    if (_trialEnded) {
      if (!_isAdmin) {
        return "Your firm's free trial has ended. Please ask your firm admin "
            'to subscribe to a plan to continue using Avdok.';
      }
      return paymentsHandledOutsideApp
          ? 'Your 7-day free trial has ended. To continue using Avdok, '
                'please subscribe to a plan. $kPaymentsNotice'
          : 'Your 7-day free trial has ended. To continue using Avdok, '
                'please subscribe to a plan.';
    }
    if (!_isAdmin) {
      return 'Your firm subscription plan has expired. Please contact your '
          'manager or boss, or be patient until resubscribed.';
    }
    return paymentsHandledOutsideApp
        ? 'Your plan has expired. $kPaymentsNotice'
        : 'Your plan has expired. Please recharge the plan to continue using the service.';
  }

  bool get _showsSubscribe =>
      _isAdmin && (!paymentsHandledOutsideApp || kMobileOpenWebsiteButton);

  bool get _isAdmin {
    final user = Globals.userDetails;
    return user?.admin == true || user?.adminAdvocate == true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isDark = theme.brightness == Brightness.dark;

    return PopScope(
      canPop: false,
      child: Dialog(
        clipBehavior: Clip.antiAlias,
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1A1A1A).withValues(alpha: 0.97)
                    : Colors.white.withValues(alpha: 0.97),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.07)
                      : Colors.black.withValues(alpha: 0.06),
                ),
              ),
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: colorScheme.error.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.error_outline_rounded,
                      size: 36,
                      color: colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    _trialEnded ? 'Free Trial Ended' : 'Subscription Expired',
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Rebuilds when the user row is refreshed from the server, so
                  // a stale cached admin flag doesn't pick the wrong message.
                  ValueListenableBuilder<UserModel?>(
                    valueListenable: Globals.userDetailsListenable,
                    builder: (context, _, _) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _message,
                          textAlign: TextAlign.center,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurface.withValues(
                              alpha: 0.65,
                            ),
                            height: 1.4,
                          ),
                        ),
                        if (_showsSubscribe) ...[
                          const SizedBox(height: 28),
                          SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: ElevatedButton.icon(
                              onPressed: () {
                                if (paymentsHandledOutsideApp) {
                                  openPaymentsWebsite();
                                } else {
                                  showSubscriptionListDialog(context);
                                }
                              },
                              icon: Icon(
                                paymentsHandledOutsideApp
                                    ? Icons.open_in_browser_rounded
                                    : Icons.bolt_rounded,
                                size: 18,
                              ),
                              label: Text(
                                paymentsHandledOutsideApp
                                    ? 'Open in browser'
                                    : 'Subscribe',
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: colorScheme.tertiary,
                                foregroundColor: colorScheme.onTertiary,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                textStyle: textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                        SizedBox(height: _showsSubscribe ? 8 : 24),
                        const PlanGateSignOutButton(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
