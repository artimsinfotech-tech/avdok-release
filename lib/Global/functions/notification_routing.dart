import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:avdok/Global/functions/home_tab_request.dart';
import 'package:avdok/all_pages_and_component_tree/Encryption/e2ee_account_sections.dart';
import 'package:avdok/Global/functions/user_permission.dart';
import 'package:avdok/Global/toast/toast_service.dart';
import 'package:avdok/services/globals.dart';
import 'package:avdok/services/auth_services.dart';
import 'package:avdok/all_pages_and_component_tree/Approvals/Phone/global_approval_phone.dart';
import 'package:avdok/all_pages_and_component_tree/Tasks/Phone/tasks_page.dart';
import 'package:avdok/all_pages_and_component_tree/My_Hr/Leave/Phone/my_hr_leave_phone.dart';
import 'package:avdok/all_pages_and_component_tree/People/Leave/Phone/leave_phone.dart';
import 'package:avdok/all_pages_and_component_tree/People/Attendance/Phone/attendance_phone.dart';
import 'package:avdok/all_pages_and_component_tree/Notifications/Phone/notifications_phone.dart';
import 'package:avdok/all_pages_and_component_tree/Calendar/Phone/calendar_page.dart';
import 'package:avdok/all_pages_and_component_tree/Settings/Phone/settings_page.dart';
import 'package:avdok/all_pages_and_component_tree/Cases/Phone/cases_page.dart';
import 'package:avdok/all_pages_and_component_tree/Master/Leave_type/Phone/leave_type_phone.dart';
import 'package:avdok/all_pages_and_component_tree/Master/Services/Phone/service_phone.dart';
import 'package:avdok/all_pages_and_component_tree/Master/Clients/Phone/clients_phone.dart';
import 'package:avdok/all_pages_and_component_tree/Accounts/Expences/Phone/expence_phone.dart';
import 'package:avdok/all_pages_and_component_tree/People/Payroll/Phone/payroll_phone.dart';
import 'package:avdok/all_pages_and_component_tree/My_Hr/Loan/Phone/my_hr_loan_phone.dart';
import 'package:avdok/all_pages_and_component_tree/People/Loan/Phone/loan_phone.dart';
import 'package:avdok/all_pages_and_component_tree/My_Hr/payslip/phone/my_hr_payslip_phone.dart';

/// Routes the user to the page referenced by a notification's `route_page`
/// value, using the app's global navigator key.
///
/// Called from notification tap handlers (FCM and local notifications) on iOS /
/// Android, so it must work when the app is:
///  * open in the foreground,
///  * running in the background, or
///  * completely terminated (cold start — the navigator and the user session
///    may not be ready yet, so we wait for them before navigating).
///
/// Because it uses [ToastService.navigatorKey] there is no dependency on a
/// BuildContext, so it is safe to call from async handlers after any gap.
class NotificationRouter {
  NotificationRouter._();

  /// FCM message ids already handled, to avoid double navigation when the same
  /// tap surfaces through more than one channel (e.g. getInitialMessage +
  /// onMessageOpenedApp).
  static final Set<String> _handledMessageIds = {};

  static bool _navigating = false;

  /// `route_page` of a login approval request (e2ee-approval-email).
  static const approvalsRoute = 'e2ee_approvals';

  /// Web: the approval email's button opens the app with
  /// `?open=e2ee_approvals`. Once the user is signed in (they may have to
  /// sign in first), the approval opens as it does from a notification.
  static Future<void> openFromWebLink() async {
    if (!kIsWeb) return;
    if (Uri.base.queryParameters['open'] != approvalsRoute) return;
    final deadline = DateTime.now().add(const Duration(minutes: 15));
    while (DateTime.now().isBefore(deadline)) {
      final navigator = ToastService.navigatorKey.currentState;
      if (navigator != null && Globals.userDetails?.firmId != null) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        go(navigator, approvalsRoute);
        return;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  /// A login approval request clicked outside the notification list: a
  /// browser notification (web) or a live notification card (web, macOS,
  /// Windows). Opens it like a tap in the list.
  static void openApprovalsNow() {
    const routePage = approvalsRoute;
    final navigator = ToastService.navigatorKey.currentState;
    if (navigator == null || !canRoute(routePage)) return;
    go(navigator, routePage);
  }

  /// OS-notification tap routing is enabled on iOS, Android, macOS and
  /// Windows. (Browser notifications only focus the window.)
  static bool get _isTapRoutingPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.windows);

  /// Must match the breakpoint in `AdaptiveHomePage`: at or above this width
  /// the app shows `HomePageWeb` (sidebar sections), below it `HomePagePhone`
  /// (bottom-nav tabs).
  static const double _wideLayoutBreakpoint = 1000;

  /// Opens the page for [routePage]. When [messageId] is provided, the same
  /// message will only ever trigger navigation once.
  static Future<void> open(String? routePage, {String? messageId}) async {
    if (!_isTapRoutingPlatform) {
      debugPrint(
        'NotificationRouter: disabled on this platform, skipping "$routePage"',
      );
      return;
    }

    if (messageId != null && !_handledMessageIds.add(messageId)) {
      // This message was already handled.
      return;
    }

    if (_navigating) return;
    _navigating = true;
    try {
      final navigator = await _waitForReadyNavigator();
      if (navigator == null) {
        debugPrint('NotificationRouter: navigator not ready, skipping route');
        return;
      }

      go(navigator, routePage);
    } finally {
      _navigating = false;
    }
  }

  /// Navigates to [routePage] on [navigator], the way the current layout shows
  /// that page.
  ///
  ///  * Wide layout (web / macOS / Windows / iPad): selects the matching
  ///    sidebar section of `HomePageWeb`.
  ///  * Phone layout: Cases, Calendar and Tasks are bottom-nav tabs of the home
  ///    screen, so we return to it and select the tab rather than pushing the
  ///    page on top. Every other destination is a standalone page and is
  ///    pushed.
  static void go(NavigatorState navigator, String? routePage) {
    final width = MediaQuery.maybeSizeOf(navigator.context)?.width ?? 0;
    if (routePage?.trim() == approvalsRoute) {
      // Login approvals. Wide layout: the approve dialog itself, over the
      // current page (it waits for the app to be ready when the tap just
      // started it). Phone: Settings, scrolled to MEMBER APPROVALS.
      navigator.popUntil((route) => route.isFirst);
      if (width >= _wideLayoutBreakpoint) {
        E2eeAccountActions.openPendingApprovals();
      } else {
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const SettingsPage(focusApprovals: true),
          ),
        );
      }
      return;
    }
    if (width >= _wideLayoutBreakpoint) {
      _goWide(navigator, routePage);
    } else {
      _goPhone(navigator, routePage);
    }
  }

  static void _goPhone(NavigatorState navigator, String? routePage) {
    final tab = _tabRequestFor(routePage);
    if (tab != null) {
      debugPrint('NotificationRouter: "$routePage" → home tab ${tab.tabIndex}');
      // Drop anything stacked above the home screen (notifications list, a
      // previously opened detail page, dialogs, ...).
      navigator.popUntil((route) => route.isFirst);
      HomeTabRequest.request(
        tabIndex: tab.tabIndex,
        openHearingsTab: tab.openHearingsTab,
        openAppointmentsTab: tab.openAppointmentsTab,
        calendarDate: tab.calendarDate,
      );
      return;
    }

    final page = _pageFor(routePage);
    debugPrint(
      'NotificationRouter: opening "$routePage" → ${page.runtimeType}',
    );
    navigator.push(MaterialPageRoute(builder: (_) => page));
  }

  static Future<void> _goWide(
    NavigatorState navigator,
    String? routePage,
  ) async {
    final target = _wideTargetFor(routePage);
    if (target == null) {
      // No sidebar section for this route (e.g. approvals live in the header).
      debugPrint('NotificationRouter: no wide-layout section for "$routePage"');
      return;
    }

    // Respect the same visibility rules as the sidebar.
    var allowed = true;
    try {
      allowed = (await watchVisibleTabIds().first).contains(target.tabId);
    } catch (_) {
      // If permissions can't be read, let the section's own checks decide.
    }
    if (!allowed) {
      ToastService.show(
        "You don't have access to this section",
        type: ToastType.error,
      );
      return;
    }

    debugPrint('NotificationRouter: "$routePage" → section ${target.tabId}');
    // Close the notification popup / any dialog that's open.
    navigator.popUntil((route) => route.isFirst);
    selectedTabId.value = target.tabId;
    if (target.tabId == 'calendar') {
      CalendarFocusRequest.request(
        openHearingsTab: target.openHearingsTab,
        openAppointmentsTab: target.openAppointmentsTab,
        date: target.calendarDate,
      );
    }
  }

  /// The `HomePageWeb` section (a `tabBarValues` id) that shows [routePage],
  /// or null if the wide layout has no such section.
  static _WideTarget? _wideTargetFor(String? routePage) {
    if (routePage == null || routePage.trim().isEmpty) return null;
    final parts = routePage.trim().split(':');
    final date = parts.length > 1
        ? DateTime.tryParse(parts.sublist(1).join(':'))
        : null;
    switch (parts.first) {
      case 'tasks':
        return const _WideTarget('tasks');
      case 'cases':
        return const _WideTarget('cases');
      case 'calendar_hearings':
        return _WideTarget(
          'calendar',
          openHearingsTab: true,
          calendarDate: date,
        );
      case 'calendar_appointments':
        return _WideTarget(
          'calendar',
          openAppointmentsTab: true,
          calendarDate: date,
        );
      case 'leave':
      case 'my_hr_leave':
        return const _WideTarget('my_hr_leave');
      case 'people_leave':
        return const _WideTarget('leave');
      case 'loan':
      case 'my_hr_loan':
        return const _WideTarget('my_hr_loan');
      case 'people_loan':
        return const _WideTarget('loan');
      case 'payslip':
      case 'my_hr_payslip':
        return const _WideTarget('my_hr_payslip');
      case 'attendance':
        return const _WideTarget('attendance');
      case 'leave_type':
        return const _WideTarget('leave_type');
      case 'services':
        return const _WideTarget('services');
      case 'clients':
        return const _WideTarget('clients');
      case 'expenses':
        return const _WideTarget('accounts_expenses');
      case 'payroll_phone':
      case 'payroll':
        return const _WideTarget('payroll');
      default:
        return null;
    }
  }

  /// Returns the home-tab destination for [routePage], or null if it isn't one
  /// of the home screen's tabs.
  static _HomeTabTarget? _tabRequestFor(String? routePage) {
    if (routePage == null || routePage.trim().isEmpty) return null;
    final parts = routePage.trim().split(':');
    final route = parts.first;
    final date = parts.length > 1
        ? DateTime.tryParse(parts.sublist(1).join(':'))
        : null;
    switch (route) {
      case 'tasks':
        return const _HomeTabTarget(HomeTabRequest.tasksTab);
      case 'cases':
        return const _HomeTabTarget(HomeTabRequest.casesTab);
      case 'calendar_hearings':
        return _HomeTabTarget(
          HomeTabRequest.calendarTab,
          openHearingsTab: true,
          calendarDate: date,
        );
      case 'calendar_appointments':
        return _HomeTabTarget(
          HomeTabRequest.calendarTab,
          openAppointmentsTab: true,
          calendarDate: date,
        );
      default:
        return null;
    }
  }

  /// Waits until the global navigator exists and the user session is restored
  /// (needed for cold starts), then returns the navigator. Returns null after
  /// [timeout].
  static Future<NavigatorState?> _waitForReadyNavigator({
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final navigator = ToastService.navigatorKey.currentState;
      if (navigator != null && _isUserLoggedIn()) {
        // Give the first frame a chance to settle before pushing a route.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return navigator;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    return null;
  }

  static bool _isUserLoggedIn() {
    if (Globals.userDetails != null) return true;
    try {
      return AuthService.currentUser != null;
    } catch (_) {
      return false;
    }
  }

  /// Returns true if [routePage] maps to a valid destination page other than
  /// the notifications list.
  static bool canRoute(String? routePage) => pageFor(routePage) != null;

  /// Returns the target widget for [routePage] if recognized, or null if
  /// invalid, empty, or pointing to the notifications list itself.
  static Widget? pageFor(String? routePage) {
    if (routePage == null || routePage.trim().isEmpty) return null;
    final cleanRoute = routePage.trim();
    if (cleanRoute == 'notifications') return null;
    return _targetPageFor(cleanRoute);
  }

  static Widget? _targetPageFor(String routePage) {
    final parts = routePage.split(':');
    final route = parts.isNotEmpty ? parts.first : routePage;
    DateTime? date;
    if (parts.length > 1) {
      date = DateTime.tryParse(parts.sublist(1).join(':'));
    }
    switch (route) {
      case approvalsRoute:
        return const SettingsPage(focusApprovals: true);
      case 'approvals':
      case 'global_approval':
      case 'global_approvals':
      case 'global_approval_phone':
        return const GlobalApprovalPhone();
      case 'tasks':
        return const TasksPage();
      case 'leave':
      case 'my_hr_leave':
        return const MyHrLeavePhone();
      case 'people_leave':
        return const LeavePhone();
      case 'loan':
      case 'my_hr_loan':
        return const MyHrLoanPhone();
      case 'people_loan':
        return const LoanPhone();
      case 'payslip':
      case 'my_hr_payslip':
        return const MyHrPayslipPhone();
      case 'attendance':
        return const AttendancePhone();
      case 'calendar_hearings':
        return CalendarPage(openHearingsTab: true, preselectedDate: date);
      case 'calendar_appointments':
        return CalendarPage(openAppointmentsTab: true, preselectedDate: date);
      case 'cases':
        return const CasesPage();
      case 'leave_type':
        return const LeaveTypePhone();
      case 'services':
        return const ServicePhone();
      case 'clients':
        return const ClientsPhone();
      case 'expenses':
        return const ExpencePhone();
      case 'payroll_phone':
      case 'payroll':
        return const PayrollPhone();
      default:
        return null;
    }
  }

  /// Maps a `route_page` value to the matching phone page widget.
  ///
  /// Calendar routes may carry a date suffix so the calendar can preselect
  /// the day the notification refers to, e.g. `calendar_hearings:2026-08-12`.
  static Widget _pageFor(String? routePage) {
    if (routePage == null || routePage.trim().isEmpty) {
      return const NotificationsPhone();
    }
    return _targetPageFor(routePage.trim()) ?? const NotificationsPhone();
  }
}

class _HomeTabTarget {
  const _HomeTabTarget(
    this.tabIndex, {
    this.openHearingsTab = false,
    this.openAppointmentsTab = false,
    this.calendarDate,
  });

  final int tabIndex;
  final bool openHearingsTab;
  final bool openAppointmentsTab;
  final DateTime? calendarDate;
}

class _WideTarget {
  const _WideTarget(
    this.tabId, {
    this.openHearingsTab = false,
    this.openAppointmentsTab = false,
    this.calendarDate,
  });

  final String tabId;
  final bool openHearingsTab;
  final bool openAppointmentsTab;
  final DateTime? calendarDate;
}
