import 'package:avdok/Global/Components/trial_status_pill.dart';
import 'dart:async';
import 'dart:math' as math;

import '../../../Global/Constants/tab_bar_values.dart';
import 'package:material_ui/material_ui.dart';
import '../../../Global/Components/unlock_by_pin.dart';
import '../../../Global/Components/adaptive_profile_avatar.dart';
import '../../../Global/theme/app_colors.dart';
import '../../../services/notification_service.dart';
import '../../../services/in_app_notification/in_app_notification_controller.dart';

import '../../../services/globals.dart';
import '../../../models/subscription_model.dart';
import '../../../Global/Components/navbar/app_sidebar.dart';
import '../../Dashboard/Web/web_dashboard_view.dart';
import '../../Cases/Web/cases_web.dart';
import '../../Calendar/Web/calendar_web.dart';
import '../../Tasks/Web/tasks_web.dart';
import '../../People/Designation/Web/designation_web.dart';
import '../../People/Attendance/Web/attendance_web.dart';
import '../../People/Leave/Web/leave_web.dart';
import '../../People/Loan/Web/loan_web.dart';
import '../../People/Payroll/Web/payroll_web.dart';
import '../../People/Holiday_List/Web/holiday_list_web.dart';
import '../../People/Attendance/Common/employee_attendance_mark.dart';
import '../../../services/attendance_service.dart';
import '../../People/Users_employee/Web/users_or_employee_web.dart';
import '../../Master/Leave_type/Web/leave_type_web.dart';
import '../../Master/Clients/Web/clients_web.dart';
import '../../Master/Services/Web/service_web.dart';
import '../../Accounts/Invoice/Web/invoice_web.dart';
import '../../Invoice_Layout/Web/invoice_layout_web.dart';
import '../../Accounts/Expences/Web/expence_web.dart';
import '../../Accounts/Receipts/Web/receipts_web.dart';
import '../../Reports/Web/reports_web.dart';
import '../../My_Hr/Attendance/Web/my_hr_attendance_web.dart';
import '../../My_Hr/Leave/Web/my_hr_leave_web.dart';
import '../../My_Hr/Loan/Web/my_hr_loan_web.dart';
import '../../My_Hr/holiday_lits/Web/my_hr_holiday_list_web.dart';
import '../../My_Hr/payslip/web/my_hr_payslip_web.dart';
import '../../Notifications/Web/notifications_web.dart';
import '../../../all_pages_and_component_tree/Onboarding/Web/user_details_comp_common_child.dart';
import '../../../all_pages_and_component_tree/Onboarding/Web/firm_details_comp_common_child.dart';
import '../../Approvals/Web/global_approval_web.dart';
import '../../../database/database.dart';
import '../../../database/sync_to_drift_and_subscribe.dart';
import '../../../services/auth_services.dart';
import '../../../services/map_service.dart';
import '../../../Global/Components/confirmation_dialog.dart';
import '../../../all_pages_and_component_tree/Onboarding/Common/delete_onboarding_account.dart';
import '../../../all_pages_and_component_tree/Onboarding/Common/onboarding_page.dart';
import '../../../services/approval_service.dart';
import 'package:rxdart/rxdart.dart';
import 'package:flutter/services.dart';
import '../../../Global/functions/check_user_manage_any_approval.dart';
import '../../../main.dart'; // For themeNotifier
import 'package:avdok/models/user_model.dart';
import 'package:avdok/models/firm_model.dart';
import '../../../all_pages_and_component_tree/Settings/Web/settings_web.dart';
import '../../Global_Search/Web/global_search_web.dart';
import '../../../database/local_to_cloud.dart';
import 'package:uuid/uuid.dart';
import '../../../Global/functions/ist_time.dart';
import '../../../Global/toast/toast_service.dart';

class HomePageWeb extends StatefulWidget {
  const HomePageWeb({super.key});

  @override
  State<HomePageWeb> createState() => _HomePageWebState();
}

class _HomePageWebState extends State<HomePageWeb> {
  final List<String> _pageIds = const [
    'dashboard',
    'cases',
    'calendar',
    'tasks',
    'designation',
    'attendance',
    'users_employees',
    'leave',
    'loan',
    'payroll',
    'holiday_list',
    'clients',
    'services',
    'leave_type',
    'accounts_invoice',
    'accounts_invoice_layout',
    'accounts_expenses',
    'accounts_receipts',
    'accounts_reports',
    'my_hr_attendance',
    'my_hr_leave',
    'my_hr_holiday_list',
    'my_hr_loan',
    'my_hr_payslip',
  ];

  final List<Widget> _pages = const [
    WebDashboardView(),
    CasesWeb(),
    CalendarWeb(),
    TasksWeb(),
    DesignationWeb(),
    AttendanceWeb(),
    UsersOrEmployeeWeb(),
    LeaveWeb(),
    LoanWeb(),
    PayrollWeb(),
    HolidayListWeb(),
    ClientsWeb(),
    ServiceWeb(),
    LeaveTypeWeb(),
    InvoiceWeb(),
    InvoiceLayoutWeb(),
    ExpenceWeb(),
    ReceiptsWeb(),
    ReportsWeb(),
    MyHrAttendanceWeb(),
    MyHrLeaveWeb(),
    MyHrHolidayListWeb(),
    MyHrLoanWeb(),
    MyHrPayslipWeb(),
  ];

  /// Indexes of the sections built so far. A section is built the first time
  /// it is opened and then kept alive; building all 24 at start-up made every
  /// one of them hold live database queries that re-ran on each sync. The
  /// dashboard (index 0) is the start page and fills DashboardCache.
  final Set<int> _builtPages = {0};

  final ValueNotifier<bool> _isSearchHovered = ValueNotifier<bool>(false);
  bool _showReceivedTab = false;
  bool _showSentTab = true;
  Stream<List<ApprovalWithUser>>? _sentStream;
  Stream<List<ApprovalWithUser>>? _receivedStream;

  @override
  void initState() {
    super.initState();
    selectedTabId.value = tabBarValues.first.id;
    _initApprovalsData();
    HardwareKeyboard.instance.addHandler(_handleGlobalKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkOnboarding();
      // Initialize FCM notifications for Web and Web-WASM
      NotificationService.initialize();
      // Request location permission after login
      MapService.requestPermission();
      if (Globals.userDetails?.firmCreated == true) {
        SyncToDriftAndSubscribe.syncAll(
          context: context,
          initialSync: Globals.afterlogin.value,
        );
      }
    });
  }

  @override
  void dispose() {
    _isSearchHovered.dispose();
    HardwareKeyboard.instance.removeHandler(_handleGlobalKey);
    super.dispose();
  }

  bool _handleGlobalKey(KeyEvent event) {
    if (event is KeyDownEvent) {
      if (event.logicalKey == LogicalKeyboardKey.keyK) {
        if (HardwareKeyboard.instance.isMetaPressed ||
            HardwareKeyboard.instance.isControlPressed) {
          _showSearch();
          return true;
        }
      }
    }
    return false;
  }

  void _showSearch() {
    showDialog(context: context, builder: (_) => const GlobalSearchWeb());
  }

  Future<void> _initApprovalsData() async {
    final user = Globals.userDetails;
    if (user == null) return;

    final isAdmin = user.admin == true || user.adminAdvocate == true;
    bool showReceived = false;
    bool showSent = true;

    if (isAdmin) {
      showReceived = true;
      showSent = false;
    } else {
      showReceived = await checkCanUserManageAnyApproval();
    }

    if (mounted) {
      setState(() {
        _showReceivedTab = showReceived;
        _showSentTab = showSent;
        if (_showSentTab) {
          _sentStream = ApprovalService.watchApprovals(
            status: 'Pending',
            onlySentByMe: true,
          ).shareValue();
        }
        if (_showReceivedTab) {
          _receivedStream = ApprovalService.watchApprovals(
            status: 'Pending',
            onlySentByMe: false,
          ).shareValue();
        }
      });
    }
  }

  void _checkOnboarding() {
    final user = Globals.userDetails;
    if (user == null) return;

    if (!user.userDetailsCreated) {
      _showOnboardingDialog(
        context: context,
        child: const UserDetailsCompCommonChild(),
      );
    } else if (!user.firmCreated) {
      _showOnboardingDialog(
        context: context,
        child: const FirmDetailsCompCommonChild(),
      );
    }
  }

  void _showOnboardingDialog({
    required BuildContext context,
    required Widget child,
  }) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => Container(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Dialog.fullscreen(
          backgroundColor: Colors.transparent,
          child: Stack(
            children: [
              SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24.0,
                  vertical: 32.0,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 450),
                    child: child,
                  ),
                ),
              ),
              SafeArea(
                child: Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (DeleteOnboardingAccount.isAvailable) ...[
                          TextButton.icon(
                            onPressed: () =>
                                DeleteOnboardingAccount.confirm(context),
                            icon: const Icon(
                              Icons.delete_forever_rounded,
                              size: 16,
                            ),
                            label: const Text('Delete account'),
                            style: TextButton.styleFrom(
                              foregroundColor: Theme.of(
                                context,
                              ).colorScheme.error,
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        TextButton.icon(
                          onPressed: () async {
                            await ConfirmationDialog.show(
                              context: context,
                              title: 'Sign Out',
                              message: 'Are you sure you want to sign out?',
                              confirmText: 'Sign out',
                              loadingText: 'Signing out...',
                              cancelText: 'Cancel',
                              isDestructive: true,
                              fromLogout: true,
                              icon: Icons.logout_rounded,
                              onConfirm: () async {
                                final navigator = Navigator.of(context);
                                await AuthService.signOut();
                                Globals.userDetails = null;
                                Globals.firmDetails = null;
                                navigator.pushAndRemoveUntil(
                                  PageRouteBuilder(
                                    pageBuilder: (_, _, _) =>
                                        const OnboardingPage(),
                                    transitionDuration: Duration.zero,
                                    reverseTransitionDuration: Duration.zero,
                                  ),
                                  (route) => false,
                                );
                              },
                            );
                          },
                          icon: const Icon(Icons.logout_rounded, size: 16),
                          label: const Text('Sign out'),
                          style: TextButton.styleFrom(
                            foregroundColor: Theme.of(
                              context,
                            ).colorScheme.error,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ).then((_) {
      _checkOnboarding();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.darkAccent : AppColors.lightAccent;

    // Soft modern canvas background for floating containers
    final canvasColor = isDark
        ? const Color(0xFF0C0C0C)
        : const Color(0xFFF1F3F6);

    final cardColor = (isDark ? const Color(0xFF181818) : Colors.white)
        .withValues(alpha: isDark ? 0.88 : 0.90);

    final cardBorder = Border.all(
      color: isDark
          ? Colors.white.withValues(alpha: 0.10)
          : colorScheme.outline.withValues(alpha: 0.45),
      width: 1,
    );

    final cardShadow = [
      BoxShadow(
        color: isDark
            ? Colors.black.withValues(alpha: 0.35)
            : Colors.black.withValues(alpha: 0.04),
        blurRadius: 10,
        offset: const Offset(0, 2),
      ),
      BoxShadow(
        color: accentColor.withValues(alpha: isDark ? 0.04 : 0.03),
        blurRadius: 16,
        offset: const Offset(0, 4),
      ),
    ];

    return Scaffold(
      backgroundColor: canvasColor,
      body: ValueListenableBuilder<bool>(
        valueListenable: Globals.afterlogin,
        builder: (context, afterLogin, child) {
          if (afterLogin) {
            return const SizedBox.shrink();
          }
          return Stack(
            children: [
              // Ambient mesh spread background of Accent (#FF852F) - mild blurry
              _MeshBackground(
                isDark: isDark,
                accentColor: accentColor,
                canvasColor: canvasColor,
              ),

              // Floating Cards Layer
              Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    // 1. Floating Header Container
                    Container(
                      height: 68,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: cardShadow,
                      ),
                      // No BackdropFilter: the card is ~90% opaque over a
                      // smooth gradient, so a blur is invisible but costs a
                      // full re-blur on every frame (very slow on Windows).
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(16),
                            border: cardBorder,
                          ),
                          padding: const EdgeInsets.only(right: 20),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              // Brand and greeting section
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // App Logo and Name - centered and matching the tabbar width (250px)
                                  SizedBox(
                                    width: 250,
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Image.asset(
                                          isDark
                                              ? 'lib/logo/Avdok_dark_mode.png'
                                              : 'lib/logo/Avdok_light_mode.png',
                                          height: 38,
                                        ),
                                        const SizedBox(width: 0),
                                        Text(
                                          'AVDOK',
                                          style: theme.textTheme.titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.bold,
                                                letterSpacing: 1.2,
                                                fontSize: 18,
                                                color: colorScheme.onSurface,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),

                                  // Divider between logo section and welcome greeting
                                  Container(
                                    width: 1,
                                    height: 32,
                                    color: colorScheme.outline.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                  const SizedBox(width: 20),

                                  // Welcome greeting
                                  ValueListenableBuilder<UserModel?>(
                                    valueListenable:
                                        Globals.userDetailsListenable,
                                    builder: (context, user, _) {
                                      final name =
                                          user?.name?.trim().isNotEmpty == true
                                          ? user!.name!
                                          : 'Advocate';
                                      return Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Text(
                                            'Welcome back,',
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                  color: colorScheme.onSurface
                                                      .withValues(alpha: 0.6),
                                                  fontSize: 12,
                                                ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.bold,
                                                  color: colorScheme.onSurface,
                                                  fontSize: 16,
                                                ),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ],
                              ),
                              const Spacer(),

                              // Right-side actions (Search, Approvals, Attendance, Notifications, Profile)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Search Bar Placeholder
                                  ValueListenableBuilder<bool>(
                                    valueListenable: _isSearchHovered,
                                    builder: (context, isHovered, _) {
                                      return InkWell(
                                        onTap: _showSearch,
                                        onHover: (value) =>
                                            _isSearchHovered.value = value,
                                        mouseCursor: SystemMouseCursors.click,
                                        borderRadius: BorderRadius.circular(20),
                                        hoverColor: Colors.transparent,
                                        child: Container(
                                          constraints: const BoxConstraints(
                                            maxWidth: 240,
                                            minWidth: 140,
                                          ),
                                          height: 40,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 16,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isHovered
                                                ? colorScheme.primary
                                                      .withValues(alpha: 0.1)
                                                : colorScheme.outline
                                                      .withValues(alpha: 0.4),
                                            borderRadius: BorderRadius.circular(
                                              20,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.search_rounded,
                                                color: colorScheme.onSurface
                                                    .withValues(alpha: 0.5),
                                                size: 18,
                                              ),
                                              const SizedBox(width: 8),
                                              Flexible(
                                                child: Text(
                                                  'Search Avdok...',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: colorScheme.onSurface
                                                        .withValues(alpha: 0.5),
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                theme.platform ==
                                                            TargetPlatform
                                                                .macOS ||
                                                        theme.platform ==
                                                            TargetPlatform.iOS
                                                    ? '⌘+K'
                                                    : 'Ctrl+K',
                                                style: TextStyle(
                                                  color: colorScheme.onSurface
                                                      .withValues(alpha: 0.4),
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                  const SizedBox(width: 12),

                                  // Approvals Button
                                  TextButton.icon(
                                    onPressed: () {
                                      showDialog(
                                        context: context,
                                        barrierDismissible: true,

                                        builder: (context) =>
                                            const GlobalApprovalWeb(),
                                      );
                                    },
                                    icon: Icon(
                                      Icons.approval_rounded,
                                      size: 18,
                                      color: colorScheme.primary,
                                    ),
                                    label: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Approvals',
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                                color: colorScheme.primary,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                        StreamBuilder<List<ApprovalWithUser>>(
                                          stream: _sentStream,
                                          builder: (context, snapshot) {
                                            final count =
                                                snapshot.data?.length ?? 0;
                                            if (count == 0) {
                                              return const SizedBox.shrink();
                                            }
                                            return Padding(
                                              padding: const EdgeInsets.only(
                                                left: 10,
                                              ),
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: Colors.green
                                                      .withValues(alpha: 0.15),
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    const Icon(
                                                      Icons
                                                          .arrow_upward_rounded,
                                                      size: 14,
                                                      color: Colors.green,
                                                    ),
                                                    const SizedBox(width: 2),
                                                    Text(
                                                      count.toString(),
                                                      style: theme
                                                          .textTheme
                                                          .labelSmall
                                                          ?.copyWith(
                                                            color: Colors.green,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                          ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                        if (_showReceivedTab)
                                          StreamBuilder<List<ApprovalWithUser>>(
                                            stream: _receivedStream,
                                            builder: (context, snapshot) {
                                              final count =
                                                  snapshot.data?.length ?? 0;
                                              if (count == 0) {
                                                return const SizedBox.shrink();
                                              }
                                              return Padding(
                                                padding: const EdgeInsets.only(
                                                  left: 6,
                                                ),
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 2,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: Colors.orange
                                                        .withValues(
                                                          alpha: 0.15,
                                                        ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          12,
                                                        ),
                                                  ),
                                                  child: Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      const Icon(
                                                        Icons
                                                            .arrow_downward_rounded,
                                                        size: 14,
                                                        color: Colors.orange,
                                                      ),
                                                      const SizedBox(width: 2),
                                                      Text(
                                                        count.toString(),
                                                        style: theme
                                                            .textTheme
                                                            .labelSmall
                                                            ?.copyWith(
                                                              color:
                                                                  Colors.orange,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                            ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                      ],
                                    ),
                                    style: TextButton.styleFrom(
                                      fixedSize: const Size.fromHeight(40),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                      backgroundColor: colorScheme.outline
                                          .withValues(alpha: 0.4),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  // Mark Attendance Button (non-admin only, when self-service enabled)
                                  ValueListenableBuilder<UserModel?>(
                                    valueListenable:
                                        Globals.userDetailsListenable,
                                    builder: (context, user, _) {
                                      final isNonAdmin =
                                          user != null &&
                                          user.admin != true &&
                                          user.adminAdvocate != true;
                                      if (!isNonAdmin) {
                                        return const SizedBox.shrink();
                                      }
                                      return ValueListenableBuilder<
                                        AttendanceConfiguration?
                                      >(
                                        valueListenable: DashboardCache
                                            .attendanceConfigNotifier,
                                        builder: (context, attendCfg, _) {
                                          final selfService =
                                              attendCfg
                                                  ?.selfServiceAttendance ==
                                              true;
                                          if (!selfService) {
                                            return const SizedBox.shrink();
                                          }
                                          return Padding(
                                            padding: const EdgeInsets.only(
                                              right: 12,
                                            ),
                                            child: _AttendanceHeaderButton(
                                              userId: user.id,
                                              cfg: attendCfg!,
                                            ),
                                          );
                                        },
                                      );
                                    },
                                  ),

                                  const _NotificationBadgeButton(),
                                  const SizedBox(width: 12),

                                  // User Avatar Placeholder
                                  // User Avatar with Profile Menu
                                  ValueListenableBuilder<UserModel?>(
                                    valueListenable:
                                        Globals.userDetailsListenable,
                                    builder: (context, user, _) {
                                      return PopupMenuButton<void>(
                                        offset: const Offset(0, 10),
                                        padding: EdgeInsets.zero,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          side: BorderSide(
                                            color: colorScheme.outline
                                                .withValues(alpha: 0.8),
                                          ),
                                        ),
                                        position: PopupMenuPosition.under,
                                        tooltip: 'Profile',
                                        itemBuilder: (context) => [
                                          PopupMenuItem<void>(
                                            enabled: false,
                                            child: Container(
                                              width: 260,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    vertical: 8,
                                                  ),
                                              child: ValueListenableBuilder<ThemeMode>(
                                                valueListenable: themeNotifier,
                                                builder: (context, _, _) {
                                                  final theme = Theme.of(
                                                    context,
                                                  );
                                                  final colorScheme =
                                                      theme.colorScheme;
                                                  final textTheme =
                                                      theme.textTheme;

                                                  return Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      // User/Firm Header
                                                      Row(
                                                        children: [
                                                          AdaptiveProfileAvatar(
                                                            // Pass the raw path — the widget resolves the
                                                            // storage URL internally, so there is no need
                                                            // to pre-resolve it here.
                                                            imageUrl:
                                                                user?.userImage,
                                                            name:
                                                                user?.name ??
                                                                '',
                                                            radius: 18,
                                                          ),
                                                          const SizedBox(
                                                            width: 12,
                                                          ),
                                                          Expanded(
                                                            child: Column(
                                                              crossAxisAlignment:
                                                                  CrossAxisAlignment
                                                                      .start,
                                                              children: [
                                                                Text(
                                                                  user?.name ??
                                                                      'User',
                                                                  style: textTheme
                                                                      .titleSmall
                                                                      ?.copyWith(
                                                                        fontWeight:
                                                                            FontWeight.bold,
                                                                      ),
                                                                  maxLines: 1,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                ),
                                                                Text(
                                                                  user?.email ??
                                                                      'Email Address',
                                                                  style: textTheme.bodySmall?.copyWith(
                                                                    color: colorScheme
                                                                        .onSurface
                                                                        .withValues(
                                                                          alpha:
                                                                              0.6,
                                                                        ),
                                                                    fontSize:
                                                                        11,
                                                                  ),
                                                                  maxLines: 1,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                      Divider(
                                                        height: 24,
                                                        color: colorScheme
                                                            .outline
                                                            .withValues(
                                                              alpha: 0.8,
                                                            ),
                                                      ),
                                                      // Subscription Info (admin only)
                                                      ValueListenableBuilder<
                                                        UserModel?
                                                      >(
                                                        valueListenable: Globals
                                                            .userDetailsListenable,
                                                        builder:
                                                            (
                                                              context,
                                                              currentUser,
                                                              _,
                                                            ) {
                                                              final currentIsAdmin =
                                                                  currentUser
                                                                          ?.admin ==
                                                                      true ||
                                                                  currentUser
                                                                          ?.adminAdvocate ==
                                                                      true;
                                                              if (!currentIsAdmin) {
                                                                return const SizedBox.shrink();
                                                              }
                                                              return ValueListenableBuilder<
                                                                SubscriptionModel?
                                                              >(
                                                                valueListenable:
                                                                    Globals
                                                                        .subscriptionDetailsListenable,
                                                                builder:
                                                                    (
                                                                      context,
                                                                      sub,
                                                                      _,
                                                                    ) {
                                                                      final planName =
                                                                          sub?.subscriptionName ??
                                                                          'No Active Plan';
                                                                      final isActive =
                                                                          sub !=
                                                                          null;
                                                                      return Padding(
                                                                        padding: const EdgeInsets.only(
                                                                          bottom:
                                                                              8,
                                                                        ),
                                                                        child: Container(
                                                                          width:
                                                                              double.infinity,
                                                                          padding: const EdgeInsets.all(
                                                                            12,
                                                                          ),
                                                                          decoration: BoxDecoration(
                                                                            color: colorScheme.primary.withValues(
                                                                              alpha: 0.1,
                                                                            ),
                                                                            borderRadius: BorderRadius.circular(
                                                                              12,
                                                                            ),
                                                                            border: Border.all(
                                                                              color: colorScheme.primary.withValues(
                                                                                alpha: 0.2,
                                                                              ),
                                                                            ),
                                                                          ),
                                                                          child: Column(
                                                                            crossAxisAlignment:
                                                                                CrossAxisAlignment.start,
                                                                            children: [
                                                                              Row(
                                                                                children: [
                                                                                  Icon(
                                                                                    Icons.verified_rounded,
                                                                                    size: 14,
                                                                                    color: colorScheme.primary,
                                                                                  ),
                                                                                  const SizedBox(
                                                                                    width: 6,
                                                                                  ),
                                                                                  Expanded(
                                                                                    child: Text(
                                                                                      isActive
                                                                                          ? '$planName Plan'
                                                                                          : 'No Active Plan',
                                                                                      style: textTheme.labelSmall?.copyWith(
                                                                                        color: colorScheme.primary,
                                                                                        fontWeight: FontWeight.bold,
                                                                                      ),
                                                                                      overflow: TextOverflow.ellipsis,
                                                                                    ),
                                                                                  ),
                                                                                  const SizedBox(
                                                                                    width: 6,
                                                                                  ),
                                                                                  ValueListenableBuilder<
                                                                                    FirmModel?
                                                                                  >(
                                                                                    valueListenable: Globals.firmDetailsListenable,
                                                                                    builder:
                                                                                        (
                                                                                          context,
                                                                                          firm,
                                                                                          _,
                                                                                        ) {
                                                                                          final paidUpto = firm?.paidUptoDate;
                                                                                          if (paidUpto ==
                                                                                              null) {
                                                                                            return const TrialStatusPill();
                                                                                          }
                                                                                          final now = DateTime.now();
                                                                                          final todayDate = DateTime(
                                                                                            now.year,
                                                                                            now.month,
                                                                                            now.day,
                                                                                          );
                                                                                          final paidUptoDate = DateTime(
                                                                                            paidUpto.year,
                                                                                            paidUpto.month,
                                                                                            paidUpto.day,
                                                                                          );
                                                                                          final expired = todayDate.isAfter(
                                                                                            paidUptoDate,
                                                                                          );
                                                                                          final daysUntilExpiry = paidUptoDate
                                                                                              .difference(
                                                                                                todayDate,
                                                                                              )
                                                                                              .inDays;

                                                                                          String? expiryText;
                                                                                          if (!expired &&
                                                                                              daysUntilExpiry <=
                                                                                                  5) {
                                                                                            expiryText = switch (daysUntilExpiry) {
                                                                                              0 => 'Will expire today',
                                                                                              1 => 'Will expire tomorrow',
                                                                                              _ => 'Will expire in $daysUntilExpiry days',
                                                                                            };
                                                                                          }

                                                                                          final color = expired
                                                                                              ? Colors.red.shade600
                                                                                              : Colors.green.shade600;

                                                                                          return Row(
                                                                                            mainAxisSize: MainAxisSize.min,
                                                                                            children: [
                                                                                              Container(
                                                                                                padding: const EdgeInsets.symmetric(
                                                                                                  horizontal: 6,
                                                                                                  vertical: 2,
                                                                                                ),
                                                                                                decoration: BoxDecoration(
                                                                                                  color: color,
                                                                                                  borderRadius: BorderRadius.circular(
                                                                                                    999,
                                                                                                  ),
                                                                                                ),
                                                                                                child: Row(
                                                                                                  mainAxisSize: MainAxisSize.min,
                                                                                                  children: [
                                                                                                    Icon(
                                                                                                      expired
                                                                                                          ? Icons.cancel_rounded
                                                                                                          : Icons.check_rounded,
                                                                                                      size: 10,
                                                                                                      color: Colors.white,
                                                                                                    ),
                                                                                                    const SizedBox(
                                                                                                      width: 2,
                                                                                                    ),
                                                                                                    Text(
                                                                                                      expired
                                                                                                          ? 'Expired'
                                                                                                          : 'Active',
                                                                                                      style: textTheme.labelSmall?.copyWith(
                                                                                                        color: Colors.white,
                                                                                                        fontWeight: FontWeight.w700,
                                                                                                        fontSize: 9,
                                                                                                      ),
                                                                                                    ),
                                                                                                  ],
                                                                                                ),
                                                                                              ),
                                                                                              if (expiryText !=
                                                                                                  null) ...[
                                                                                                const SizedBox(
                                                                                                  width: 6,
                                                                                                ),
                                                                                                Container(
                                                                                                  padding: const EdgeInsets.symmetric(
                                                                                                    horizontal: 6,
                                                                                                    vertical: 2,
                                                                                                  ),
                                                                                                  decoration: BoxDecoration(
                                                                                                    color: colorScheme.error,
                                                                                                    borderRadius: BorderRadius.circular(
                                                                                                      999,
                                                                                                    ),
                                                                                                  ),
                                                                                                  child: Text(
                                                                                                    expiryText,
                                                                                                    style: textTheme.labelSmall?.copyWith(
                                                                                                      color: Colors.white,
                                                                                                      fontWeight: FontWeight.w700,
                                                                                                      fontSize: 9,
                                                                                                    ),
                                                                                                  ),
                                                                                                ),
                                                                                              ],
                                                                                            ],
                                                                                          );
                                                                                        },
                                                                                  ),
                                                                                ],
                                                                              ),
                                                                            ],
                                                                          ),
                                                                        ),
                                                                      );
                                                                    },
                                                              );
                                                            },
                                                      ),
                                                    ],
                                                  );
                                                },
                                              ),
                                            ),
                                          ),
                                          PopupMenuItem<void>(
                                            onTap: () {
                                              showSettingsWebDialog(context);
                                            },
                                            mouseCursor:
                                                SystemMouseCursors.click,
                                            child:
                                                ValueListenableBuilder<
                                                  ThemeMode
                                                >(
                                                  valueListenable:
                                                      themeNotifier,
                                                  builder: (context, _, _) {
                                                    final colorScheme =
                                                        Theme.of(
                                                          context,
                                                        ).colorScheme;
                                                    return ListTile(
                                                      mouseCursor:
                                                          SystemMouseCursors
                                                              .click,
                                                      leading: Icon(
                                                        Icons.settings_outlined,
                                                        size: 18,
                                                        color: colorScheme
                                                            .onSurface,
                                                      ),
                                                      title: const Text(
                                                        'Settings',
                                                      ),
                                                      contentPadding:
                                                          EdgeInsets.zero,
                                                      dense: true,
                                                      horizontalTitleGap: 8,
                                                    );
                                                  },
                                                ),
                                          ),
                                          PopupMenuItem<void>(
                                            enabled: false,
                                            child: ValueListenableBuilder<ThemeMode>(
                                              valueListenable: themeNotifier,
                                              builder: (context, currentMode, _) {
                                                final colorScheme = Theme.of(
                                                  context,
                                                ).colorScheme;
                                                final textTheme = Theme.of(
                                                  context,
                                                ).textTheme;
                                                return Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                            top: 8,
                                                            bottom: 12,
                                                          ),
                                                      child: Text(
                                                        'Appearance',
                                                        style: textTheme
                                                            .labelSmall
                                                            ?.copyWith(
                                                              color: colorScheme
                                                                  .primary
                                                                  .withValues(
                                                                    alpha: 0.6,
                                                                  ),
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                              letterSpacing:
                                                                  0.5,
                                                            ),
                                                      ),
                                                    ),
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.all(
                                                            6,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: colorScheme
                                                            .outline
                                                            .withValues(
                                                              alpha: 0.4,
                                                            ),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              16,
                                                            ),
                                                      ),
                                                      child: Row(
                                                        mainAxisAlignment:
                                                            MainAxisAlignment
                                                                .spaceBetween,
                                                        children: [
                                                          _ThemeOptionButton(
                                                            icon: Icons
                                                                .light_mode_rounded,
                                                            label: 'Light',
                                                            isSelected:
                                                                currentMode ==
                                                                ThemeMode.light,
                                                            onTap: () =>
                                                                themeNotifier
                                                                    .setThemeMode(
                                                                      ThemeMode
                                                                          .light,
                                                                    ),
                                                          ),
                                                          _ThemeOptionButton(
                                                            icon: Icons
                                                                .dark_mode_rounded,
                                                            label: 'Dark',
                                                            isSelected:
                                                                currentMode ==
                                                                ThemeMode.dark,
                                                            onTap: () =>
                                                                themeNotifier
                                                                    .setThemeMode(
                                                                      ThemeMode
                                                                          .dark,
                                                                    ),
                                                          ),
                                                          _ThemeOptionButton(
                                                            icon: Icons
                                                                .settings_brightness_rounded,
                                                            label: 'System',
                                                            isSelected:
                                                                currentMode ==
                                                                ThemeMode
                                                                    .system,
                                                            onTap: () =>
                                                                themeNotifier
                                                                    .setThemeMode(
                                                                      ThemeMode
                                                                          .system,
                                                                    ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    const SizedBox(height: 8),
                                                  ],
                                                );
                                              },
                                            ),
                                          ),
                                          // Lock App option (only when PIN is set).
                                          if (user?.hasPin ?? false)
                                            PopupMenuItem<void>(
                                              onTap: () {
                                                // The lock screen is rendered by the single global
                                                // UnlockByPin instance, which ignores duplicate lock requests.
                                                UnlockByPin.requestLock();
                                              },
                                              mouseCursor:
                                                  SystemMouseCursors.click,
                                              child:
                                                  ValueListenableBuilder<
                                                    ThemeMode
                                                  >(
                                                    valueListenable:
                                                        themeNotifier,
                                                    builder: (context, _, _) {
                                                      final colorScheme =
                                                          Theme.of(
                                                            context,
                                                          ).colorScheme;
                                                      return ListTile(
                                                        mouseCursor:
                                                            SystemMouseCursors
                                                                .click,
                                                        leading: Icon(
                                                          Icons
                                                              .lock_outline_rounded,
                                                          size: 18,
                                                          color: colorScheme
                                                              .onSurface,
                                                        ),
                                                        title: const Text(
                                                          'Lock App',
                                                        ),
                                                        contentPadding:
                                                            EdgeInsets.zero,
                                                        dense: true,
                                                        horizontalTitleGap: 8,
                                                      );
                                                    },
                                                  ),
                                            ),
                                          PopupMenuItem<void>(
                                            height: 1,
                                            padding: EdgeInsets.zero,
                                            enabled: false,
                                            child:
                                                ValueListenableBuilder<
                                                  ThemeMode
                                                >(
                                                  valueListenable:
                                                      themeNotifier,
                                                  builder: (context, _, _) {
                                                    return Divider(
                                                      height: 1,
                                                      color: Theme.of(context)
                                                          .colorScheme
                                                          .outline
                                                          .withValues(
                                                            alpha: 0.8,
                                                          ),
                                                    );
                                                  },
                                                ),
                                          ),
                                          PopupMenuItem<void>(
                                            onTap: () {
                                              Future.microtask(() {
                                                if (!context.mounted) return;
                                                ConfirmationDialog.show(
                                                  context: context,
                                                  title: 'Sign Out',
                                                  message:
                                                      'Are you sure you want to sign out from the app?',
                                                  confirmText: 'Sign Out',
                                                  loadingText: 'Logging out...',
                                                  isDestructive: true,
                                                  fromLogout: true,
                                                  icon: Icons.logout_rounded,
                                                  onConfirm: () async {
                                                    final navigator =
                                                        Navigator.of(context);
                                                    try {
                                                      await AuthService.signOut();
                                                      Globals.userDetails =
                                                          null;
                                                      Globals.firmDetails =
                                                          null;
                                                      navigator.pushAndRemoveUntil(
                                                        PageRouteBuilder(
                                                          pageBuilder:
                                                              (
                                                                context,
                                                                animation,
                                                                secondaryAnimation,
                                                              ) =>
                                                                  const OnboardingPage(),
                                                          transitionDuration:
                                                              Duration.zero,
                                                          reverseTransitionDuration:
                                                              Duration.zero,
                                                        ),
                                                        (route) => false,
                                                      );
                                                    } catch (e) {
                                                      // Handle error if needed
                                                    }
                                                  },
                                                );
                                              });
                                            },
                                            mouseCursor:
                                                SystemMouseCursors.click,
                                            child:
                                                ValueListenableBuilder<
                                                  ThemeMode
                                                >(
                                                  valueListenable:
                                                      themeNotifier,
                                                  builder: (context, _, _) {
                                                    final colorScheme =
                                                        Theme.of(
                                                          context,
                                                        ).colorScheme;
                                                    return ListTile(
                                                      mouseCursor:
                                                          SystemMouseCursors
                                                              .click,
                                                      leading: Icon(
                                                        Icons.logout_rounded,
                                                        size: 18,
                                                        color:
                                                            colorScheme.error,
                                                      ),
                                                      title: Text(
                                                        'Sign Out',
                                                        style: TextStyle(
                                                          color:
                                                              colorScheme.error,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          fontSize: 14,
                                                        ),
                                                      ),
                                                      contentPadding:
                                                          EdgeInsets.zero,
                                                      dense: true,
                                                      horizontalTitleGap: 8,
                                                    );
                                                  },
                                                ),
                                          ),
                                        ],
                                        child: MouseRegion(
                                          cursor: SystemMouseCursors.click,
                                          child: AdaptiveProfileAvatar(
                                            // Pass the raw path — the widget resolves the
                                            // storage URL internally, so there is no need
                                            // to pre-resolve it here.
                                            imageUrl: user?.userImage,
                                            name: user?.name ?? '',
                                            radius: 20,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // 2 & 3. Row of Floating Left Tabbar and Floating Body Container
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 2. Floating Left Tabbar Section
                          const AppSidebar(),
                          const SizedBox(width: 8),

                          // 3. Floating Body Section
                          Expanded(
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                boxShadow: cardShadow,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(16),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: cardColor,
                                    borderRadius: BorderRadius.circular(16),
                                    border: cardBorder,
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: ValueListenableBuilder<String>(
                                    valueListenable: selectedTabId,
                                    builder: (context, selectedId, child) {
                                      final index = _pageIds.indexOf(
                                        selectedId,
                                      );

                                      if (index != -1) {
                                        _builtPages.add(index);
                                        return IndexedStack(
                                          index: index,
                                          children: [
                                            for (
                                              var i = 0;
                                              i < _pages.length;
                                              i++
                                            )
                                              if (_builtPages.contains(i))
                                                // Hidden sections keep their
                                                // state but not their
                                                // animations: a running
                                                // ticker on a hidden page
                                                // redraws the whole window
                                                // every frame.
                                                TickerMode(
                                                  enabled: i == index,
                                                  child: RepaintBoundary(
                                                    child: _pages[i],
                                                  ),
                                                )
                                              else
                                                const SizedBox.shrink(),
                                          ],
                                        );
                                      }

                                      return Center(
                                        child: Text(
                                          'Content for ${selectedId.toUpperCase()} goes here.',
                                          style: theme.textTheme.bodyLarge
                                              ?.copyWith(
                                                color: colorScheme.onSurface
                                                    .withValues(alpha: 0.6),
                                              ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Ambient mesh spread background with soft radial blur orbs of Accent (#FF852F).
class _MeshBackground extends StatelessWidget {
  final bool isDark;
  final Color accentColor;
  final Color canvasColor;

  const _MeshBackground({
    required this.isDark,
    required this.accentColor,
    required this.canvasColor,
  });

  @override
  Widget build(BuildContext context) {
    // Static: its own layer, so repaints of the pages never repaint it.
    return Positioned.fill(
      child: RepaintBoundary(
        child: Container(
          color: canvasColor,
          child: Stack(
            children: [
              // Top-right enlarged mesh orb
              Positioned(
                top: -260,
                right: -180,
                width: 1400,
                height: 1100,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        accentColor.withValues(alpha: isDark ? 0.16 : 0.14),
                        accentColor.withValues(alpha: isDark ? 0.06 : 0.05),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.55, 1.0],
                    ),
                  ),
                ),
              ),

              // Top-left enlarged mesh orb
              Positioned(
                top: -140,
                left: -100,
                width: 750,
                height: 620,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        accentColor.withValues(alpha: isDark ? 0.12 : 0.10),
                        accentColor.withValues(alpha: isDark ? 0.04 : 0.03),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.50, 1.0],
                    ),
                  ),
                ),
              ),

              // Bottom-left enlarged mesh orb
              Positioned(
                bottom: -150,
                left: -120,
                width: 850,
                height: 850,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        accentColor.withValues(alpha: isDark ? 0.14 : 0.12),
                        accentColor.withValues(alpha: isDark ? 0.05 : 0.04),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.50, 1.0],
                    ),
                  ),
                ),
              ),

              // Bottom-right corner ambient mesh spread
              Positioned(
                bottom: -200,
                right: -200,
                width: 950,
                height: 950,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        accentColor.withValues(alpha: isDark ? 0.18 : 0.16),
                        accentColor.withValues(alpha: isDark ? 0.07 : 0.06),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.45, 1.0],
                    ),
                  ),
                ),
              ),

              // Bottom-right corner focal glow (anchored directly at the corner)
              Positioned(
                bottom: -100,
                right: -100,
                width: 650,
                height: 650,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        accentColor.withValues(alpha: isDark ? 0.20 : 0.18),
                        accentColor.withValues(alpha: isDark ? 0.08 : 0.07),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.40, 1.0],
                    ),
                  ),
                ),
              ),

              // Center / Center-right enlarged mesh orb
              Positioned(
                top: 220,
                right: 120,
                width: 750,
                height: 650,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        accentColor.withValues(alpha: isDark ? 0.09 : 0.08),
                        accentColor.withValues(alpha: isDark ? 0.03 : 0.02),
                        Colors.transparent,
                      ],
                      stops: const [0.0, 0.55, 1.0],
                    ),
                  ),
                ),
              ),

              // The orbs are radial gradients that already fade to
              // transparent; the full-window sigma-70 blur that used to sit
              // here was re-run on every frame and was the costliest thing
              // the GPU did.
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemeOptionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _ThemeOptionButton({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Expanded(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: Duration.zero,
            curve: Curves.easeInOut,
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: isSelected ? colorScheme.surface : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              boxShadow: isSelected
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : [],
              border: Border.all(
                color: isSelected
                    ? colorScheme.primary.withValues(alpha: 0.1)
                    : Colors.transparent,
                width: 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: isSelected
                      ? colorScheme.primary
                      : colorScheme.onSurface.withValues(alpha: 0.4),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                    color: isSelected
                        ? colorScheme.primary
                        : colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Isolated widget for the notification bell + badge + popup.
/// By keeping stream subscriptions here (via setState), rebuilds are
/// scoped entirely to this widget — the parent tree is never touched,
/// so the PopupMenuButton overlay and NotificationsWeb state are never
/// accidentally disposed when the unread count changes.
class _NotificationBadgeButton extends StatefulWidget {
  const _NotificationBadgeButton();

  @override
  State<_NotificationBadgeButton> createState() =>
      _NotificationBadgeButtonState();
}

class _NotificationBadgeButtonState extends State<_NotificationBadgeButton>
    with SingleTickerProviderStateMixin {
  int _unreadCount = 0;
  StreamSubscription? _sub;

  final GlobalKey<PopupMenuButtonState<void>> _menuKey =
      GlobalKey<PopupMenuButtonState<void>>();
  final InAppNotificationController _inApp =
      InAppNotificationController.instance;

  /// Swings the bell when a live notification arrives.
  late final AnimationController _ring = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    _sub = NotificationService.unreadCountStream.listen((count) {
      if (mounted) setState(() => _unreadCount = count);
    });
    // Live in-app cards (web / macOS / Windows) grow out of this bell.
    _inApp.attachBell(context);
    _inApp.openPanel = _openPanel;
    _inApp.arrivals.addListener(_onArrival);
  }

  void _openPanel() => _menuKey.currentState?.showButtonMenu();

  void _onArrival() {
    if (mounted) _ring.forward(from: 0);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _inApp.arrivals.removeListener(_onArrival);
    _inApp.detachBell(context);
    if (_inApp.openPanel == _openPanel) _inApp.openPanel = null;
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return PopupMenuButton<void>(
      key: _menuKey,
      offset: const Offset(0, 4),
      padding: EdgeInsets.zero,
      color: Colors.transparent,
      elevation: 0,
      constraints: const BoxConstraints(minWidth: 450, maxWidth: 450),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      position: PopupMenuPosition.under,
      tooltip: 'Notifications',
      itemBuilder: (context) {
        // Snapshot the current last read time when the menu opens.
        // This snapshot is passed to NotificationsWeb to maintain a stable
        // unread UI even if a background sync updates the global value.
        final readAtSnapshot = lastNotificationReadAt.value;
        return [
          PopupMenuItem<void>(
            enabled: false,
            padding: EdgeInsets.zero,
            child: NotificationsWeb(lastReadAtSnapshot: readAtSnapshot),
          ),
        ];
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: colorScheme.outline.withValues(alpha: 0.4),
            shape: BoxShape.circle,
          ),
          child: Center(
            child: Badge(
              isLabelVisible: _unreadCount > 0,
              label: Text('$_unreadCount'),
              child: AnimatedBuilder(
                animation: _ring,
                builder: (context, child) {
                  final t = _ring.value;
                  // Damped swing from the top of the bell.
                  final angle =
                      math.sin(t * math.pi * 6) * 0.38 * (1 - t) * (1 - t);
                  return Transform.rotate(
                    angle: angle,
                    alignment: Alignment.topCenter,
                    child: child,
                  );
                },
                child: Icon(
                  Icons.notifications_none_rounded,
                  color: colorScheme.onSurface,
                  size: 20,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Header attendance button that shows a live status tag:
///   • "Check In"  – no record yet
///   • "Check Out" – checked in but not out (and checkout is required)
///   • "Marked"    – fully done (or only check-in needed and it's done)
class _AttendanceHeaderButton extends StatefulWidget {
  final String userId;
  final AttendanceConfiguration cfg;

  const _AttendanceHeaderButton({required this.userId, required this.cfg});

  @override
  State<_AttendanceHeaderButton> createState() =>
      _AttendanceHeaderButtonState();
}

class _AttendanceHeaderButtonState extends State<_AttendanceHeaderButton> {
  StreamSubscription<List<AttendanceData>>? _sub;
  AttendanceData? _todayRecord;
  bool _loading = false;

  bool get _isSelfServiceOnly {
    final cfg = widget.cfg;
    return cfg.selfServiceAttendance == true &&
        cfg.useQr == false &&
        cfg.otpAttendance == false &&
        cfg.needLocation == false &&
        cfg.fieldAttendance == false &&
        cfg.setCheckinTimeGlobal == false &&
        cfg.setCheckoutTimeGlobal == false;
  }

  bool get _isQrSelfServiceOnly {
    final cfg = widget.cfg;
    return cfg.selfServiceAttendance == true &&
        cfg.useQr == true &&
        cfg.otpAttendance == false &&
        cfg.needLocation == false &&
        cfg.fieldAttendance == false &&
        cfg.setCheckinTimeGlobal == false &&
        cfg.setCheckoutTimeGlobal == false;
  }

  bool get _checkoutEnabled => widget.cfg.setCheckoutTimeGlobal;

  @override
  void initState() {
    super.initState();
    _sub = AttendanceService.streamAttendance(date: DateTime.now()).listen((
      records,
    ) {
      final today = records.where((r) => r.employeeId == widget.userId).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (mounted) {
        setState(() => _todayRecord = today.isNotEmpty ? today.first : null);
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _directCheckIn() async {
    if (_loading) return;
    if (!Globals.checkInternetWithToast()) return;
    await ConfirmationDialog.show(
      context: context,
      title: 'Mark Attendance',
      message: 'Mark your attendance for today?',
      confirmText: 'Check In',
      icon: Icons.fingerprint_rounded,
      onConfirm: () async {
        if (!Globals.checkInternetWithToast()) return;
        if (mounted) setState(() => _loading = true);
        try {
          await IstTime.sync();
          if (!mounted) return;
          final nowUtc = IstTime.utcNow;
          final today = IstTime.today;
          final firmId = Globals.firmDetails?.id;
          await LocalToCloud.syncData(
            context: context,
            ops: [
              SyncOp(
                tableName: 'attendance',
                type: SyncType.insert,
                description: 'Check-in',
                data: {
                  'id': const Uuid().v4(),
                  'created_at': nowUtc.toIso8601String(),
                  'employee_id': widget.userId,
                  'firm_id': firmId,
                  'date': today.toIso8601String(),
                  'starts_at': nowUtc.toIso8601String(),
                  'check_in_qr_or_code_or_none': 'none',
                  'row_deleted': false,
                },
              ),
            ],
            popOnSuccess: false,
            onPop: () => ToastService.show(
              'Attendance marked successfully',
              type: ToastType.success,
            ),
          );
        } finally {
          if (mounted) setState(() => _loading = false);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final record = _todayRecord;

    final bool checkedIn = record?.startsAt != null;
    final bool checkedOut = record?.endsAt != null;
    final bool needsCheckout = _checkoutEnabled;
    final bool isMarkedByAdmin =
        record?.markedById != null && record?.markedById != widget.userId;

    final String label;
    final Color tagColor;
    final IconData icon;

    if (isMarkedByAdmin) {
      label = 'Marked';
      tagColor = Colors.green;
      icon = Icons.check_circle_outline_rounded;
    } else if (!checkedIn) {
      label = 'Check In';
      tagColor = cs.primary;
      icon = _isQrSelfServiceOnly
          ? Icons.qr_code_scanner_rounded
          : Icons.fingerprint_rounded;
    } else if (!checkedOut && needsCheckout) {
      label = 'Check Out';
      tagColor = cs.error;
      icon = Icons.fingerprint_rounded;
    } else {
      label = 'Marked';
      tagColor = Colors.green;
      icon = Icons.check_circle_outline_rounded;
    }

    final bool useDirectInsert =
        (_isSelfServiceOnly || _isQrSelfServiceOnly) && !checkedIn;

    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: TextButton(
        onPressed: (_loading)
            ? null
            : () {
                if (!Globals.checkInternetWithToast()) return;
                if (useDirectInsert) {
                  _directCheckIn();
                } else {
                  showEmployeeAttendanceMark(context);
                }
              },
        style: TextButton.styleFrom(
          fixedSize: const Size.fromHeight(40),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          backgroundColor: tagColor.withValues(alpha: 0.1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        child: useDirectInsert && _loading
            ? SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: tagColor,
                ),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: tagColor),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tagColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
