import 'package:avdok/Global/Components/trial_status_pill.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import '../../../Global/navigation/slide_page_route.dart';
import '../../../Global/widgets/file_viewer.dart';
import '../../../Global/Components/adaptive_profile_avatar.dart';
import '../../../database/database.dart';
import '../../../services/globals.dart';
import '../../../models/user_model.dart';
import '../../../models/subscription_model.dart';
import '../../../models/firm_model.dart';
import 'package:material_ui/material_ui.dart';
import '../../../Global/Constants/tab_bar_values.dart';
import '../../People/Attendance/Phone/attendance_phone.dart';
import '../../People/Designation/Phone/designations_page.dart';
import '../../People/Users_employee/Phone/users_or_employee_page.dart';
import '../../People/Leave/Phone/leave_phone.dart';
import '../../People/Loan/Phone/loan_phone.dart';
import '../../People/Payroll/Phone/payroll_phone.dart';
import '../../People/Holiday_List/Phone/holiday_list_phone.dart';
import '../../Master/Clients/Phone/clients_phone.dart';
import '../../Master/Leave_type/Phone/leave_type_phone.dart';
import '../../Master/Services/Phone/service_phone.dart';
import '../../Accounts/Invoice/Phone/invoice_phone.dart';
import '../../Invoice_Layout/Phone/invoice_layout_phone.dart';
import '../../Accounts/Expences/Phone/expence_phone.dart';
import '../../Accounts/Receipts/Phone/receipts_phone.dart';
import '../../Reports/Phone/reports_phone.dart';
import '../../My_Hr/Attendance/Phone/my_hr_attendance_phone.dart';
import '../../My_Hr/Leave/Phone/my_hr_leave_phone.dart';
import '../../My_Hr/Loan/Phone/my_hr_loan_phone.dart';
import '../../My_Hr/holiday_lits/Phone/my_hr_holiday_list_phone.dart';
import '../../My_Hr/payslip/phone/my_hr_payslip_phone.dart';
import '../../Approvals/Phone/global_approval_phone.dart';
import '../../../services/approval_service.dart';
import 'package:rxdart/rxdart.dart';
import '../../../Global/functions/check_user_manage_any_approval.dart';
import '../../../Global/functions/user_permission.dart';
import '../../File_Manager/Phone/file_manager_phone.dart';
import '../../../Global/Components/drive_accounts_panel.dart';
import '../../../services/google_drive_service.dart';
import 'settings_page.dart';
import 'view_or_edit.dart';

class MorePage extends StatefulWidget {
  const MorePage({super.key});

  @override
  State<MorePage> createState() => _MorePageState();
}

class _MorePageState extends State<MorePage> {
  bool _showReceivedTab = false;
  bool _showSentTab = true;
  Stream<List<ApprovalWithUser>>? _sentStream;
  Stream<List<ApprovalWithUser>>? _receivedStream;

  // Pending People counts feeding the Loan / Leave row badges — same data
  // and gating as the web sidebar's badges.
  int _pendingLoanCount = 0;
  int _pendingLeaveCount = 0;
  Set<String> _managedApprovalIds = {};
  StreamSubscription? _pendingLoansSub;
  StreamSubscription? _pendingLeavesSub;
  StreamSubscription<Set<String>>? _managedApprovalSub;

  @override
  void initState() {
    super.initState();
    _initApprovalsData();
    _initPendingCountStreams();
    _watchManagedApprovalIds();
    // The firm record can arrive after login — restart the pending-count
    // streams when it does (same as the web sidebar).
    Globals.firmDetailsListenable.addListener(_initPendingCountStreams);
    // The Google Drive feature is switched off for this release — see
    // [GoogleDriveService.featureEnabled]. Skip the account fetch (and the
    // realtime channel it starts) until the feature returns.
    if (GoogleDriveService.featureEnabled) {
      unawaited(GoogleDriveService.instance.loadSavedAccounts());
    }
  }

  @override
  void dispose() {
    Globals.firmDetailsListenable.removeListener(_initPendingCountStreams);
    _pendingLoansSub?.cancel();
    _pendingLeavesSub?.cancel();
    _managedApprovalSub?.cancel();
    super.dispose();
  }

  /// Watches the firm's pending loan requests and leave applications for the
  /// Loan / Leave row badges — the same Drift streams the web sidebar uses.
  void _initPendingCountStreams() {
    _pendingLoansSub?.cancel();
    _pendingLeavesSub?.cancel();

    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      if (mounted && (_pendingLoanCount != 0 || _pendingLeaveCount != 0)) {
        setState(() {
          _pendingLoanCount = 0;
          _pendingLeaveCount = 0;
        });
      }
      return;
    }

    final db = AppDatabase.instance;

    _pendingLoansSub =
        (db.select(db.loans)..where(
              (l) =>
                  l.firmId.equals(firmId) &
                  l.status.equals('Pending') &
                  l.rowDeleted.equals(false),
            ))
            .watch()
            .listen((pendingLoans) {
              if (mounted) {
                setState(() => _pendingLoanCount = pendingLoans.length);
              }
            });

    _pendingLeavesSub =
        (db.select(db.leaves)..where(
              (l) =>
                  l.firmId.equals(firmId) &
                  (l.status.equals('Pending') | l.status.equals('Submitted')) &
                  l.rowDeleted.equals(false),
            ))
            .watch()
            .listen((pendingLeaves) {
              if (mounted) {
                setState(() => _pendingLeaveCount = pendingLeaves.length);
              }
            });
  }

  /// Tracks the tabs whose approvals the signed-in user can action — the
  /// badge gate shared with the web sidebar.
  void _watchManagedApprovalIds() {
    if (Globals.userDetails == null) return;
    _managedApprovalSub?.cancel();
    _managedApprovalSub = watchManagesApprovalIds().listen((ids) {
      if (!mounted) return;
      setState(() => _managedApprovalIds = ids);
    });
  }

  /// Count pill for the People › Loan / Leave rows. Shown only when the user
  /// can manage that feature's approvals (admins always can), matching the
  /// web sidebar's badge logic. Returns null when there is nothing to show.
  Widget? _peoplePendingBadge(BuildContext context, String tabId) {
    final isAdmin =
        Globals.userDetails?.admin == true ||
        Globals.userDetails?.adminAdvocate == true;
    if (!isAdmin && !_managedApprovalIds.contains(tabId)) return null;

    final count = switch (tabId) {
      'loan' => _pendingLoanCount,
      'leave' => _pendingLeaveCount,
      _ => 0,
    };
    if (count <= 0) return null;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        '$count',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: Colors.orange,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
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

  String _formatBytes(double bytes) {
    if (bytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    var i = 0;
    var doubleBytes = bytes;
    while (doubleBytes >= 1024 && i < suffixes.length - 1) {
      doubleBytes /= 1024;
      i++;
    }
    return '${doubleBytes.toStringAsFixed(doubleBytes >= 10 ? 0 : 1)} ${suffixes[i]}';
  }

  Stream<Set<String>>? _cachedVisibleTabsStream;
  String? _cachedVisibleTabsKey;

  /// Returns the shared tab-visibility stream for [user].
  ///
  /// [watchVisibleTabIds] reads `Globals.userDetails` eagerly and opens a new
  /// Drift `watch()` every call, so it must not be invoked from `build()`:
  /// each rebuild would hand `StreamBuilder` a new stream, forcing it to
  /// resubscribe and momentarily report no data. The stream is cached and
  /// only rebuilt when the identity/role of the signed-in user actually
  /// changes, and `shareValue()` replays the latest set to every section.
  Stream<Set<String>> _visibleTabsStream(UserModel? user) {
    final key =
        '${user?.userId}|${user?.designationId}|'
        '${user?.admin}|${user?.adminAdvocate}';
    if (_cachedVisibleTabsStream == null || _cachedVisibleTabsKey != key) {
      _cachedVisibleTabsKey = key;
      _cachedVisibleTabsStream = watchVisibleTabIds().shareValue();
    }
    return _cachedVisibleTabsStream!;
  }

  Widget? _getPageForTabId(String tabId) {
    const pageMap = <String, Widget Function()>{
      'users_employees': UsersOrEmployeePage.new,
      'designation': DesignationsPage.new,
      'attendance': AttendancePhone.new,
      'leave': LeavePhone.new,
      'loan': LoanPhone.new,
      'payroll': PayrollPhone.new,
      'holiday_list': HolidayListPhone.new,
      'leave_type': LeaveTypePhone.new,
      'clients': ClientsPhone.new,
      'services': ServicePhone.new,
      'accounts_invoice': InvoicePhone.new,
      'accounts_expenses': ExpencePhone.new,
      'accounts_receipts': ReceiptsPhone.new,
      'accounts_invoice_layout': InvoiceLayoutPhone.new,
      'accounts_reports': ReportsPhone.new,
      'my_hr_attendance': MyHrAttendancePhone.new,
      'my_hr_leave': MyHrLeavePhone.new,
      'my_hr_loan': MyHrLoanPhone.new,
      'my_hr_holiday_list': MyHrHolidayListPhone.new,
      'my_hr_payslip': MyHrPayslipPhone.new,
    };
    final factory = pageMap[tabId];
    return factory != null ? factory() : null;
  }

  static const _excludedRootIds = {
    'dashboard',
    'master',
    'cases',
    'calendar',
    'tasks',
    'people',
    'accounts',
    'my_hr',
  };

  List<Widget> _buildSectionItems(
    BuildContext context, {
    required String parentId,
    required Set<String> visibleTabs,
    required bool isAdmin,
    String subtitlePrefix = 'Manage',
  }) {
    final children = tabBarValues
        .where((t) => t.parentId == parentId && t.isSubTab)
        .toList();

    final List<Widget> items = [];
    for (final child in children) {
      if (!isAdmin && !visibleTabs.contains(child.id)) continue;
      final page = _getPageForTabId(child.id);
      if (items.isNotEmpty) items.add(_buildDivider(context));
      items.add(
        _buildSettingsItem(
          context,
          icon: child.icon ?? Icons.tab_rounded,
          title: child.name,
          subtitle: '$subtitlePrefix ${child.name.toLowerCase()}',
          // Pending-approval counts ride on the People › Loan / Leave rows.
          trailing: parentId == 'people'
              ? _peoplePendingBadge(context, child.id)
              : null,
          onTap: page != null
              ? () {
                  Navigator.push(
                    context,
                    SlidePageRoute(builder: (context) => page),
                  );
                }
              : null,
        ),
      );
    }
    return items;
  }

  List<Widget> _buildRootSectionItems(
    BuildContext context, {
    required Set<String> visibleTabs,
    required bool isAdmin,
  }) {
    final rootTabs = tabBarValues
        .where(
          (t) =>
              !t.isSubTab &&
              !_excludedRootIds.contains(t.id) &&
              t.showInSideBar &&
              (isAdmin || visibleTabs.contains(t.id)),
        )
        .toList();

    final List<Widget> items = [];
    for (final tab in rootTabs) {
      final page = _getPageForTabId(tab.id);
      if (items.isNotEmpty) items.add(_buildDivider(context));
      items.add(
        _buildSettingsItem(
          context,
          icon: tab.icon ?? Icons.tab_rounded,
          title: tab.name,
          subtitle: 'Manage ${tab.name.toLowerCase()}',
          onTap: page != null
              ? () {
                  Navigator.push(
                    context,
                    SlidePageRoute(builder: (context) => page),
                  );
                }
              : null,
        ),
      );
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final firm = Globals.firmDetails;
    final firmName = firm?.firmName ?? 'Firm Name';

    return PopScope(
      canPop: false,
      child: PhoneScaffold(
        backgroundColor: colorScheme.surface,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          backgroundColor: colorScheme.surface,
          elevation: 0,
          centerTitle: false,
          title: Text(
            'More',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colorScheme.onSurface,
            ),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          children: [
            // User Profile Header
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colorScheme.outline.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 1),
                ),
              ),
              child: Column(
                children: [
                  ValueListenableBuilder<dynamic>(
                    valueListenable: Globals.userDetailsListenable,
                    builder: (context, user, _) {
                      return InkWell(
                        onTap: () {
                          Navigator.push(
                            context,
                            SlidePageRoute(
                              builder: (context) => const SettingsPage(),
                            ),
                          );
                        },
                        borderRadius: BorderRadius.circular(14),
                        child: Row(
                          children: [
                            AdaptiveProfileAvatar(
                              imageUrl: user?.userImage,
                              name: user?.name ?? 'User',
                              radius: 32,
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    user?.name ?? 'User Name',
                                    style: textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    user?.email ?? 'email@example.com',
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurface.withValues(
                                        alpha: 0.6,
                                      ),
                                    ),
                                  ),
                                  // Subscription Info
                                  ValueListenableBuilder<UserModel?>(
                                    valueListenable:
                                        Globals.userDetailsListenable,
                                    builder: (context, currentUser, _) {
                                      final currentIsAdmin =
                                          currentUser?.admin == true ||
                                          currentUser?.adminAdvocate == true;
                                      if (!currentIsAdmin) {
                                        return const SizedBox.shrink();
                                      }
                                      return ValueListenableBuilder<
                                        SubscriptionModel?
                                      >(
                                        valueListenable: Globals
                                            .subscriptionDetailsListenable,
                                        builder: (context, sub, _) {
                                          final planName =
                                              sub?.subscriptionName ??
                                              'No Active Plan';
                                          final isActive = sub != null;
                                          return Padding(
                                            padding: const EdgeInsets.only(
                                              top: 8,
                                            ),
                                            child: Container(
                                              width: double.infinity,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 6,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: colorScheme.primary
                                                    .withValues(alpha: 0.1),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                border: Border.all(
                                                  color: colorScheme.primary
                                                      .withValues(alpha: 0.2),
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
                                                        color:
                                                            colorScheme.primary,
                                                      ),
                                                      const SizedBox(width: 6),
                                                      Expanded(
                                                        child: Text(
                                                          isActive
                                                              ? '$planName Plan'
                                                              : 'No Active Plan',
                                                          style: textTheme
                                                              .labelSmall
                                                              ?.copyWith(
                                                                color:
                                                                    colorScheme
                                                                        .primary,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                              ),
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                      ),
                                                      const SizedBox(width: 6),
                                                      ValueListenableBuilder<
                                                        FirmModel?
                                                      >(
                                                        valueListenable: Globals
                                                            .firmDetailsListenable,
                                                        builder: (context, firm, _) {
                                                          final paidUpto = firm
                                                              ?.paidUptoDate;
                                                          if (paidUpto ==
                                                              null) {
                                                            return const SizedBox.shrink();
                                                          }
                                                          final now =
                                                              DateTime.now();
                                                          final todayDate =
                                                              DateTime(
                                                                now.year,
                                                                now.month,
                                                                now.day,
                                                              );
                                                          final paidUptoDate =
                                                              DateTime(
                                                                paidUpto.year,
                                                                paidUpto.month,
                                                                paidUpto.day,
                                                              );
                                                          final expired =
                                                              todayDate.isAfter(
                                                                paidUptoDate,
                                                              );

                                                          final color = expired
                                                              ? Colors
                                                                    .red
                                                                    .shade600
                                                              : Colors
                                                                    .green
                                                                    .shade600;

                                                          return Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              Container(
                                                                padding:
                                                                    const EdgeInsets.symmetric(
                                                                      horizontal:
                                                                          6,
                                                                      vertical:
                                                                          2,
                                                                    ),
                                                                decoration:
                                                                    BoxDecoration(
                                                                      color:
                                                                          color,
                                                                      borderRadius:
                                                                          BorderRadius.circular(
                                                                            999,
                                                                          ),
                                                                    ),
                                                                child: Row(
                                                                  mainAxisSize:
                                                                      MainAxisSize
                                                                          .min,
                                                                  children: [
                                                                    Icon(
                                                                      expired
                                                                          ? Icons.cancel_rounded
                                                                          : Icons.check_rounded,
                                                                      size: 10,
                                                                      color: Colors
                                                                          .white,
                                                                    ),
                                                                    const SizedBox(
                                                                      width: 2,
                                                                    ),
                                                                    Text(
                                                                      expired
                                                                          ? 'Expired'
                                                                          : 'Active',
                                                                      style: textTheme.labelSmall?.copyWith(
                                                                        color: Colors
                                                                            .white,
                                                                        fontWeight:
                                                                            FontWeight.w700,
                                                                        fontSize:
                                                                            9,
                                                                      ),
                                                                    ),
                                                                  ],
                                                                ),
                                                              ),
                                                            ],
                                                          );
                                                        },
                                                      ),
                                                    ],
                                                  ),
                                                  Align(
                                                    alignment:
                                                        Alignment.centerRight,
                                                    child: ValueListenableBuilder<FirmModel?>(
                                                      valueListenable: Globals
                                                          .firmDetailsListenable,
                                                      builder: (context, firm, _) {
                                                        final paidUpto =
                                                            firm?.paidUptoDate;
                                                        if (paidUpto == null) {
                                                          return const TrialStatusPill();
                                                        }
                                                        final now =
                                                            DateTime.now();
                                                        final todayDate =
                                                            DateTime(
                                                              now.year,
                                                              now.month,
                                                              now.day,
                                                            );
                                                        final paidUptoDate =
                                                            DateTime(
                                                              paidUpto.year,
                                                              paidUpto.month,
                                                              paidUpto.day,
                                                            );
                                                        final expired =
                                                            todayDate.isAfter(
                                                              paidUptoDate,
                                                            );
                                                        final daysUntilExpiry =
                                                            paidUptoDate
                                                                .difference(
                                                                  todayDate,
                                                                )
                                                                .inDays;

                                                        String? expiryText;
                                                        if (!expired &&
                                                            daysUntilExpiry <=
                                                                5) {
                                                          expiryText = switch (daysUntilExpiry) {
                                                            0 =>
                                                              'Will expire today',
                                                            1 =>
                                                              'Will expire tomorrow',
                                                            _ =>
                                                              'Will expire in $daysUntilExpiry days',
                                                          };
                                                        }

                                                        if (expiryText ==
                                                            null) {
                                                          return const SizedBox.shrink();
                                                        }

                                                        return Padding(
                                                          padding:
                                                              const EdgeInsets.only(
                                                                top: 4,
                                                              ),
                                                          child: Container(
                                                            padding:
                                                                const EdgeInsets.symmetric(
                                                                  horizontal: 6,
                                                                  vertical: 2,
                                                                ),
                                                            decoration: BoxDecoration(
                                                              color: colorScheme
                                                                  .error,
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                    999,
                                                                  ),
                                                            ),
                                                            child: Text(
                                                              expiryText,
                                                              style: textTheme
                                                                  .labelSmall
                                                                  ?.copyWith(
                                                                    color: Colors
                                                                        .white,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w700,
                                                                    fontSize: 9,
                                                                  ),
                                                            ),
                                                          ),
                                                        );
                                                      },
                                                    ),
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
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: colorScheme.onSurface.withValues(
                                alpha: 0.4,
                              ),
                              size: 20,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            if (firm != null) ...[
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: colorScheme.outline.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 1),
                  ),
                ),
                child: Column(
                  children: [
                    InkWell(
                      onTap:
                          (Globals.userDetails?.admin == true ||
                              Globals.userDetails?.adminAdvocate == true)
                          ? () {
                              Navigator.push(
                                context,
                                SlidePageRoute(
                                  builder: (context) => const ViewOrEditPage(
                                    type: ViewOrEditType.firm,
                                  ),
                                ),
                              );
                            }
                          : null,
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: firm.firmLogo != null
                                    ? colorScheme.surfaceContainerHighest
                                    : Theme.of(context).brightness ==
                                          Brightness.light
                                    ? Colors.black
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(8),
                                image: firm.firmLogo != null
                                    ? DecorationImage(
                                        image: storageImageProvider(
                                          firm.firmLogo!,
                                        ),
                                        fit: BoxFit.cover,
                                      )
                                    : null,
                              ),
                              alignment: Alignment.center,
                              child: firm.firmLogo == null
                                  ? Icon(
                                      Icons.apartment_rounded,
                                      size: 18,
                                      color:
                                          Theme.of(context).brightness ==
                                              Brightness.light
                                          ? Colors.white
                                          : Colors.black,
                                    )
                                  : null,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    firmName,
                                    style: textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (firm.city != null || firm.state != null)
                                    Text(
                                      [firm.city, firm.state]
                                          .where(
                                            (s) => s != null && s.isNotEmpty,
                                          )
                                          .join(', '),
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colorScheme.onSurface.withValues(
                                          alpha: 0.5,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (Globals.userDetails?.admin == true ||
                                Globals.userDetails?.adminAdvocate == true)
                              Icon(
                                Icons.chevron_right_rounded,
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.4,
                                ),
                                size: 20,
                              ),
                          ],
                        ),
                      ),
                    ),
                    Divider(
                      height: 1,
                      thickness: 1,
                      indent: 16,
                      endIndent: 16,
                      color: colorScheme.outline.withValues(alpha: 0.6),
                    ),
                    InkWell(
                      onTap: () {
                        Navigator.push(
                          context,
                          SlidePageRoute(
                            builder: (context) => const FileManagerPhone(),
                          ),
                        );
                      },
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Builder(
                          builder: (context) {
                            final double usedBytes = firm.usedStorage ?? 0.0;
                            final double allocatedBytes =
                                firm.allocatedStorage ?? 0.0;
                            final double percentage = allocatedBytes > 0
                                ? (usedBytes / allocatedBytes).clamp(0.0, 1.0)
                                : 0.0;

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color:
                                            colorScheme.surfaceContainerHighest,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      alignment: Alignment.center,
                                      child: Icon(
                                        Icons.cloud_outlined,
                                        size: 18,
                                        color: colorScheme.onSurface.withValues(
                                          alpha: 0.7,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Storage',
                                            style: textTheme.bodyMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                          Text(
                                            '${_formatBytes(usedBytes)} / ${_formatBytes(allocatedBytes)}',
                                            style: textTheme.bodySmall
                                                ?.copyWith(
                                                  color: colorScheme.onSurface
                                                      .withValues(alpha: 0.5),
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      color: colorScheme.onSurface.withValues(
                                        alpha: 0.4,
                                      ),
                                      size: 20,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Container(
                                  height: 6,
                                  width: double.infinity,
                                  decoration: BoxDecoration(
                                    color: colorScheme.outline.withValues(
                                      alpha: 0.5,
                                    ),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                  child: LayoutBuilder(
                                    builder: (context, constraints) {
                                      return Align(
                                        alignment: Alignment.centerLeft,
                                        child: Container(
                                          width:
                                              constraints.maxWidth * percentage,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: percentage > 0.9
                                                  ? [
                                                      Colors.redAccent,
                                                      Colors.red,
                                                    ]
                                                  : percentage > 0.75
                                                  ? [
                                                      Colors.orangeAccent,
                                                      Colors.orange,
                                                    ]
                                                  : [
                                                      colorScheme.primary
                                                          .withValues(
                                                            alpha: 0.7,
                                                          ),
                                                      colorScheme.primary,
                                                    ],
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              3,
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color:
                                                    (percentage > 0.9
                                                            ? Colors.red
                                                            : percentage > 0.75
                                                            ? Colors.orange
                                                            : colorScheme
                                                                  .primary)
                                                        .withValues(alpha: 0.3),
                                                blurRadius: 4,
                                                offset: const Offset(0, 1),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                    ListenableBuilder(
                      // User details also matter: `hasDriveAccess` matches
                      // permissions against `Globals.userDetails.id`, so the
                      // gate must re-evaluate when those arrive late too.
                      listenable: Listenable.merge([
                        GoogleDriveService.instance.accountsRevision,
                        Globals.userDetailsListenable,
                      ]),
                      builder: (context, _) {
                        // Feature switched off this release — hide the card.
                        if (!GoogleDriveService.featureEnabled ||
                            !GoogleDriveService.instance.hasDriveAccess) {
                          return const SizedBox.shrink();
                        }
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Divider(
                              height: 1,
                              thickness: 1,
                              indent: 16,
                              endIndent: 16,
                              color: colorScheme.outline.withValues(alpha: 0.6),
                            ),
                            const DriveAccountsPanel(
                              padding: EdgeInsets.fromLTRB(16, 12, 16, 14),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),

            // APPROVALS
            _buildSectionHeader(context, 'APPROVALS'),
            _buildSettingsGroup(
              context,
              children: [_buildApprovalItem(context)],
            ),

            // MASTER
            ValueListenableBuilder<UserModel?>(
              valueListenable: Globals.userDetailsListenable,
              builder: (context, user, _) {
                final isAdmin =
                    user?.admin == true || user?.adminAdvocate == true;
                return StreamBuilder<Set<String>>(
                  stream: _visibleTabsStream(user),
                  builder: (context, snapshot) {
                    final visibleTabs = snapshot.data ?? {};

                    final items = _buildSectionItems(
                      context,
                      parentId: 'master',
                      visibleTabs: visibleTabs,
                      isAdmin: isAdmin,
                    );

                    if (items.isEmpty) return const SizedBox.shrink();

                    return Column(
                      children: [
                        // Every section owns the gap that precedes it, so the
                        // spacing collapses together with the section when the
                        // user has no visible items in it.
                        const SizedBox(height: 24),
                        Row(children: [_buildSectionHeader(context, 'MASTER')]),
                        _buildSettingsGroup(context, children: items),
                      ],
                    );
                  },
                );
              },
            ),

            // PEOPLE
            ValueListenableBuilder<UserModel?>(
              valueListenable: Globals.userDetailsListenable,
              builder: (context, user, _) {
                final isAdmin =
                    user?.admin == true || user?.adminAdvocate == true;
                return StreamBuilder<Set<String>>(
                  stream: _visibleTabsStream(user),
                  builder: (context, snapshot) {
                    final visibleTabs = snapshot.data ?? {};

                    final items = _buildSectionItems(
                      context,
                      parentId: 'people',
                      visibleTabs: visibleTabs,
                      isAdmin: isAdmin,
                    );

                    if (items.isEmpty) return const SizedBox.shrink();

                    return Column(
                      children: [
                        const SizedBox(height: 24),
                        Row(children: [_buildSectionHeader(context, 'PEOPLE')]),
                        _buildSettingsGroup(context, children: items),
                      ],
                    );
                  },
                );
              },
            ),

            // ACCOUNTS
            ValueListenableBuilder<UserModel?>(
              valueListenable: Globals.userDetailsListenable,
              builder: (context, user, _) {
                final isAdmin =
                    user?.admin == true || user?.adminAdvocate == true;
                return StreamBuilder<Set<String>>(
                  stream: _visibleTabsStream(user),
                  builder: (context, snapshot) {
                    final visibleTabs = snapshot.data ?? {};

                    final items = _buildSectionItems(
                      context,
                      parentId: 'accounts',
                      visibleTabs: visibleTabs,
                      isAdmin: isAdmin,
                    );

                    if (items.isEmpty) return const SizedBox.shrink();

                    return Column(
                      children: [
                        const SizedBox(height: 24),
                        Row(
                          children: [_buildSectionHeader(context, 'ACCOUNTS')],
                        ),
                        _buildSettingsGroup(context, children: items),
                      ],
                    );
                  },
                );
              },
            ),

            // MY HR
            ValueListenableBuilder<UserModel?>(
              valueListenable: Globals.userDetailsListenable,
              builder: (context, user, _) {
                final isAdmin =
                    user?.admin == true || user?.adminAdvocate == true;
                // Admins/owners do not have their own HR record.
                if (isAdmin) return const SizedBox.shrink();
                return StreamBuilder<Set<String>>(
                  stream: _visibleTabsStream(user),
                  builder: (context, snapshot) {
                    final visibleTabs = snapshot.data ?? {};

                    final items = _buildSectionItems(
                      context,
                      parentId: 'my_hr',
                      visibleTabs: visibleTabs,
                      isAdmin: false,
                      subtitlePrefix: 'View your',
                    );

                    if (items.isEmpty) return const SizedBox.shrink();

                    return Column(
                      children: [
                        const SizedBox(height: 24),
                        Row(children: [_buildSectionHeader(context, 'MY HR')]),
                        _buildSettingsGroup(context, children: items),
                      ],
                    );
                  },
                );
              },
            ),

            // OTHERS
            ValueListenableBuilder<UserModel?>(
              valueListenable: Globals.userDetailsListenable,
              builder: (context, user, _) {
                final isAdmin =
                    user?.admin == true || user?.adminAdvocate == true;
                return StreamBuilder<Set<String>>(
                  stream: _visibleTabsStream(user),
                  builder: (context, snapshot) {
                    final visibleTabs = snapshot.data ?? {};

                    final items = _buildRootSectionItems(
                      context,
                      visibleTabs: visibleTabs,
                      isAdmin: isAdmin,
                    );

                    if (items.isEmpty) return const SizedBox.shrink();

                    return Column(
                      children: [
                        const SizedBox(height: 24),
                        Row(children: [_buildSectionHeader(context, 'OTHERS')]),
                        _buildSettingsGroup(context, children: items),
                      ],
                    );
                  },
                );
              },
            ),
            // Bottom breathing room for the scroll view.
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, left: 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );
  }

  Widget _buildSettingsGroup(
    BuildContext context, {
    required List<Widget> children,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.outline.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: colorScheme.outline.withValues(alpha: 1),
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _buildSettingsItem(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    VoidCallback? onTap,
    Widget? trailing,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap ?? () {},
        mouseCursor: SystemMouseCursors.click,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 20, color: colorScheme.onSurface),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[trailing, const SizedBox(width: 8)],
              Icon(
                Icons.chevron_right_rounded,
                color: colorScheme.onSurface.withValues(alpha: 0.4),
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildApprovalItem(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          Navigator.push(
            context,
            SlidePageRoute(
              builder: (context) {
                return const GlobalApprovalPhone();
              },
            ),
          );
        },
        mouseCursor: SystemMouseCursors.click,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.approval_rounded,
                  size: 20,
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Approvals',
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Manage pending approvals',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StreamBuilder<List<ApprovalWithUser>>(
                    stream: _sentStream,
                    builder: (context, snapshot) {
                      final count = snapshot.data?.length ?? 0;
                      if (count == 0) {
                        return const SizedBox.shrink();
                      }
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.green.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.arrow_upward_rounded,
                              size: 14,
                              color: Colors.green,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              count.toString(),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: Colors.green,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  if (_showReceivedTab)
                    StreamBuilder<List<ApprovalWithUser>>(
                      stream: _receivedStream,
                      builder: (context, snapshot) {
                        final count = snapshot.data?.length ?? 0;
                        if (count == 0) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.arrow_downward_rounded,
                                  size: 14,
                                  color: Colors.orange,
                                ),
                                const SizedBox(width: 2),
                                Text(
                                  count.toString(),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: Colors.orange,
                                    fontWeight: FontWeight.bold,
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
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                color: colorScheme.onSurface.withValues(alpha: 0.4),
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDivider(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 1,
      indent: 72,
      color: Theme.of(context).colorScheme.outline.withValues(alpha: 1),
    );
  }
}
