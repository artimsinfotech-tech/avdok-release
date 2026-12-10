import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/globals.dart';

import '../../../My_Hr/Loan/Common/apply_for_loan.dart';
import '../../Payroll/Common/recurring_payroll_item.dart'
    show formatMonthYear, parseMonthYear;
import 'loan_card.dart';

/// Loan details panel shown on the right side of the Loan web page.
///
/// Loan rows are streamed directly from the local Drift `loan` table for the
/// selected employee, so both People → Loan and My HR → Loan update as soon as
/// a loan is created, approved, rejected, activated, repaid or settled.
///
/// [showHeader] allows embedding the panel in summary mode (My HR → Loan),
/// without the "{name}'s Loans" header row.
import '../../../../Global/functions/salary_helpers.dart';
export '../../../../Global/functions/salary_helpers.dart'
    show isEmployeeSalaryConfigured;

class LoanDetailsPanel extends StatefulWidget {
  final AppUser selectedEmp;

  /// When true the panel renders as a phone modal bottom sheet (drag
  /// handle) and the Request tab opens on "Pending Requests".
  final bool asBottomSheet;

  /// Whether to show the panel header ("{name}'s Loans" + New Loan button).
  final bool showHeader;

  /// Whether to place the two section cards side by side in a row, filling
  /// the fixed panel height (each scrolls internally when content
  /// overflows). When false, they stack vertically.
  final bool sideBySide;

  /// Whether the panel shows the logged-in user's own loans (My HR → Loan).
  /// In that mode the "Pending Requests" view is always available — an
  /// employee must be able to see their own application — while the
  /// approve / deny actions still require the loan manage-approval
  /// permission (or the admin role).
  final bool isSelfService;

  const LoanDetailsPanel({
    super.key,
    required this.selectedEmp,
    this.asBottomSheet = false,
    this.showHeader = true,
    this.sideBySide = false,
    this.isSelfService = false,
  });

  @override
  State<LoanDetailsPanel> createState() => _LoanDetailsPanelState();
}

class _LoanDetailsPanelState extends State<LoanDetailsPanel>
    with SingleTickerProviderStateMixin {
  final DateFormat _dateFormat = DateFormat('dd MMM yyyy');
  final DateFormat _monthYearFormat = DateFormat('MMM yyyy');

  late TabController _tabController;

  String _requestView = 'Loan History';
  List<Loan> _ongoingLoans = [];
  List<Loan> _pendingRequests = [];
  List<Loan> _requestHistory = [];
  List<Loan> _settledLoans = [];

  StreamSubscription<List<Loan>>? _loansSub;
  StreamSubscription<PerEmpSalaryData?>? _salarySub;
  StreamSubscription<Permission>? _permSub;
  bool _canManageApproval = false;
  bool _hasSalary = false;
  bool _isSalaryLoaded = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_handleTabSelection);
    // The Request tab opens on "Pending Requests" for whoever can action
    // requests: admins (known synchronously) as well as self-service (My HR)
    // and the People › Loan phone bottom sheet. Everyone else — including
    // permissioned managers, whose rights resolve asynchronously via the
    // watched permission below — starts on "Loan History".
    final user = Globals.userDetails;
    final isAdmin = user?.admin == true || user?.adminAdvocate == true;
    _canManageApproval = isAdmin;
    _requestView = widget.isSelfService || widget.asBottomSheet || isAdmin
        ? 'Pending Requests'
        : 'Loan History';
    _watchLoans();
    _watchSalary();
    _permSub = watchUserPermission('loan').listen((p) {
      if (!mounted) return;
      final canManageApproval = p.hasManagesApproval;
      if (_canManageApproval == canManageApproval) return;
      setState(() {
        _canManageApproval = canManageApproval;
        if (canManageApproval) {
          // Approval rights just resolved to true (designation-based
          // managers load asynchronously): switch the Request tab to
          // "Pending Requests", the default view for whoever can action
          // requests.
          _requestView = 'Pending Requests';
        } else if (!widget.isSelfService && !widget.asBottomSheet) {
          // Rights revoked — self-service and the phone bottom sheet keep
          // "Pending Requests" selectable regardless of the permission; only
          // fall back when the view would actually disappear.
          _requestView = 'Loan History';
        }
      });
    });
  }

  void _handleTabSelection() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant LoanDetailsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedEmp.id != widget.selectedEmp.id) {
      _watchLoans();
      _watchSalary();
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_handleTabSelection);
    _tabController.dispose();
    _loansSub?.cancel();
    _salarySub?.cancel();
    _permSub?.cancel();
    super.dispose();
  }

  void _watchSalary() {
    _salarySub?.cancel();
    _isSalaryLoaded = false;
    final firmId = Globals.firmDetails?.id;
    final empId = widget.selectedEmp.id;
    if (firmId == null || empId.isEmpty) {
      if (mounted) {
        setState(() {
          _hasSalary = false;
          _isSalaryLoaded = true;
        });
      }
      return;
    }

    final db = AppDatabase.instance;
    _salarySub =
        (db.select(db.perEmpSalary)..where(
              (t) =>
                  t.firmId.equals(firmId) &
                  t.employeeId.equals(empId) &
                  t.rowDeleted.equals(false),
            ))
            .watchSingleOrNull()
            .listen((salaryRow) {
              if (!mounted) return;
              setState(() {
                _hasSalary = isEmployeeSalaryConfigured(salaryRow);
                _isSalaryLoaded = true;
              });
            });
  }

  void _watchLoans() {
    _loansSub?.cancel();

    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      if (mounted) {
        setState(() {
          _ongoingLoans = [];
          _pendingRequests = [];
          _requestHistory = [];
          _settledLoans = [];
        });
      }
      return;
    }

    final db = AppDatabase.instance;
    final query = db.select(db.loans)
      ..where(
        (loan) =>
            loan.firmId.equals(firmId) &
            loan.employeeId.equals(widget.selectedEmp.id) &
            loan.rowDeleted.equals(false),
      )
      ..orderBy([
        (loan) =>
            OrderingTerm(expression: loan.createdAt, mode: OrderingMode.desc),
      ]);

    _loansSub = query.watch().listen((loans) {
      if (!mounted) return;
      setState(() {
        // 'Approved' counts as ongoing: approval is what makes the loan live
        // for the employee. Nothing in the app ever transitions a loan to
        // 'Active' (there is no separate disbursement step), so filtering on
        // 'Active' alone left this section permanently empty.
        _ongoingLoans = loans
            .where(
              (loan) => loan.status == 'Active' || loan.status == 'Approved',
            )
            .toList();
        _pendingRequests = loans
            .where((loan) => loan.status == 'Pending')
            .toList();
        // History keeps only rejected requests — approved loans now show in
        // the Ongoing section, settled ones in the Settled view.
        _requestHistory = loans
            .where((loan) => loan.status == 'Rejected')
            .toList();
        _settledLoans = loans
            .where((loan) => loan.status == 'Settled')
            .toList();
      });
    });
  }

  String _loanNote(Loan loan) {
    if (loan.status == 'Rejected' &&
        loan.deniedReason != null &&
        loan.deniedReason!.trim().isNotEmpty) {
      return 'Denied. Reason: ${loan.deniedReason!.trim()}';
    }
    return loan.reason?.trim() ?? '';
  }

  String _formatAmount(num amount) => '₹${amount.toStringAsFixed(0)}';

  String _formatDate(DateTime? date) {
    if (date == null) return 'N/A';
    return _dateFormat.format(date);
  }

  /// 'Oct 2026' — the loan's EMI months are stored as 'yyyy-MM' text, so the
  /// day is never shown.
  String _formatMonthYear(String? monthYear) {
    final parsed = parseMonthYear(monthYear);
    if (parsed == null) return 'N/A';
    return _monthYearFormat.format(parsed);
  }

  /// Sort key for the Settled view — the settlement month (settled_on is a
  /// 'yyyy-MM' key, so a month is all it can express) when present, else the
  /// row's creation time.
  DateTime _settledSortKey(Loan loan) =>
      parseMonthYear(loan.settledOn) ?? loan.createdAt;

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
    required ColorScheme cs,
    required TextTheme textTheme,
  }) {
    return _LoanEmptyState(
      icon: icon,
      title: title,
      subtitle: subtitle,
      cs: cs,
      textTheme: textTheme,
    );
  }

  Widget _buildBadge({
    required String label,
    required Color color,
    IconData? icon,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 10,
      vertical: 6,
    ),
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  /// Builds the modern [LoanCard] shown in the Ongoing/Settled lists.
  /// [expandStatement] pre-expands the EMI statement (single-loan lists).
  Widget _buildLoanSummaryCard(
    BuildContext context,
    Loan loan, {
    bool expandStatement = false,
  }) {
    return LoanCard(
      data: LoanCardData(
        title: loan.loanTitle ?? 'Loan',
        statusLabel: loan.status,
        amount: loan.loanAmount ?? 0,
        balance: loan.balanceAmount ?? loan.loanAmount ?? 0,
        emi: loan.emiAmount,
        tenureMonths: loan.tenureMonths ?? 0,
        // The EMI schedule is month-granularity ('yyyy-MM'); loans raised
        // before the schedule existed fall back to the creation month.
        emiStartMonth:
            parseMonthYear(loan.emiStartMonthYear) ??
            DateTime(loan.createdAt.year, loan.createdAt.month),
        emiEndMonth: parseMonthYear(loan.emiEndMonthYear),
        settledOn: parseMonthYear(loan.settledOn),
        note: _loanNote(loan),
        statement: LoanCardData.parseStatement(loan.statement),
      ),
      expandStatement: expandStatement,
    );
  }

  /// "Tenure X" label — whole years render as years, everything else as
  /// months (e.g. "Tenure 2 years", "Tenure 18 months").
  String _tenureLabel(Loan loan) {
    final m = loan.tenureMonths ?? 0;
    if (m >= 12 && m % 12 == 0) {
      final y = m ~/ 12;
      return '$y ${y == 1 ? 'year' : 'years'}';
    }
    return '$m ${m == 1 ? 'month' : 'months'}';
  }

  Color _statusColor(ColorScheme cs, String status) {
    switch (status) {
      case 'Active':
        return Colors.teal;
      case 'Pending':
        return Colors.orange;
      case 'Approved':
        return Colors.green;
      case 'Rejected':
        return Colors.red;
      case 'Settled':
        return Colors.blueGrey;
      default:
        return cs.primary;
    }
  }

  /// Icon-only action button used in the request card's title row
  /// (Edit / Delete on a pending request). Pressing either action first
  /// requires an active internet connection — offline presses are rejected
  /// with a toast instead of opening the form / firing the delete.
  Widget _iconActionButton({
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback? onPressed,
  }) {
    return IconButton(
      onPressed: onPressed == null
          ? null
          : () {
              if (!Globals.checkInternetWithToast()) return;
              onPressed();
            },
      icon: Icon(icon, size: 20, color: color),
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
      padding: const EdgeInsets.all(6),
    );
  }

  /// Builds the compact card used in the Pending Requests / Loan History
  /// lists — the richer [LoanCard] is reserved for the Ongoing/Settled
  /// section.
  Widget _buildRequestCard(
    BuildContext context,
    Loan loan, {
    VoidCallback? onApprove,
    VoidCallback? onDeny,
    VoidCallback? onEdit,
    VoidCallback? onDelete,
  }) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final statusColor = _statusColor(cs, loan.status);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outline.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // Title + status badge hug each other on the left;
                        // the owner actions (Edit / Delete) are pinned to the
                        // far right end of the card. The Expanded wrapper is
                        // what consumes the free space — a Spacer alongside a
                        // loose Flexible would only claim half of it and leave
                        // the buttons floating mid-card.
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  loan.loanTitle ?? 'Loan',
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _buildBadge(
                                label: loan.status,
                                color: statusColor,
                              ),
                            ],
                          ),
                        ),
                        // Owner actions on a still-pending request
                        // (self-service): Edit opens the Apply-for-Loan
                        // form pre-filled, Delete removes it.
                        if (onEdit != null) ...[
                          const SizedBox(width: 4),
                          _iconActionButton(
                            icon: Icons.edit_outlined,
                            color: cs.primary,
                            tooltip: 'Edit',
                            onPressed: onEdit,
                          ),
                        ],
                        if (onDelete != null) ...[
                          const SizedBox(width: 2),
                          _iconActionButton(
                            icon: Icons.delete_outline_rounded,
                            color: Colors.red,
                            tooltip: 'Delete',
                            onPressed: onDelete,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${_formatAmount(loan.loanAmount ?? 0)} · applied on ${_formatDate(loan.createdAt)}',
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildBadge(
                label: 'Tenure ${_tenureLabel(loan)}',
                color: cs.primary,
                icon: Icons.timelapse,
              ),
              _buildBadge(
                label:
                    'Balance ${_formatAmount(loan.balanceAmount ?? loan.loanAmount ?? 0)}',
                color: Colors.teal,
                icon: Icons.payments_outlined,
              ),
              if (loan.emiAmount != null)
                _buildBadge(
                  label: 'EMI ${_formatAmount(loan.emiAmount!)}',
                  color: Colors.indigo,
                  icon: Icons.savings_outlined,
                ),
              if (loan.emiStartMonthYear != null)
                _buildBadge(
                  label:
                      'EMI starts ${_formatMonthYear(loan.emiStartMonthYear)}',
                  color: Colors.indigo,
                  icon: Icons.event_repeat_outlined,
                ),
              if (loan.emiEndMonthYear != null)
                _buildBadge(
                  label: 'EMI ends ${_formatMonthYear(loan.emiEndMonthYear)}',
                  color: Colors.deepOrange,
                  icon: Icons.event_available_outlined,
                ),
              if (loan.settledOn != null)
                _buildBadge(
                  label: 'Settled ${_formatMonthYear(loan.settledOn)}',
                  color: Colors.blueGrey,
                  icon: Icons.verified_outlined,
                ),
            ],
          ),
          if (_loanNote(loan).isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              _loanNote(loan),
              style: textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.65),
              ),
            ),
          ],
          // Approve / deny actions — same style as LeaveDetailTile.
          if (onApprove != null || onDeny != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: ElevatedButton.icon(
                      onPressed: onApprove,
                      icon: const Icon(Icons.check_circle_outline, size: 16),
                      label: const Text(
                        'Approve',
                        style: TextStyle(fontSize: 12),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.withValues(alpha: 0.1),
                        foregroundColor: Colors.green,
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        side: const BorderSide(color: Colors.green),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: ElevatedButton.icon(
                      onPressed: onDeny,
                      icon: const Icon(Icons.cancel_outlined, size: 16),
                      label: const Text('Deny', style: TextStyle(fontSize: 12)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red.withValues(alpha: 0.1),
                        foregroundColor: Colors.red,
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        side: const BorderSide(color: Colors.red),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Request tab: shows pending requests or loan history based on [_requestView].
  Widget _buildRequestTabView(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final canSeePending =
        _canManageApproval || widget.isSelfService || widget.asBottomSheet;
    final showPending = canSeePending && _requestView == 'Pending Requests';
    final records = showPending ? _pendingRequests : _requestHistory;

    if (records.isEmpty) {
      return Center(
        child: _buildEmptyState(
          icon: showPending
              ? Icons.assignment_late_outlined
              : Icons.archive_outlined,
          title: showPending
              ? 'No pending loan requests'
              : 'No loan history found',
          subtitle: showPending
              ? 'All loan requests have already been processed.'
              : 'No historical loan request records are available.',
          cs: cs,
          textTheme: textTheme,
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: records.length,
      itemBuilder: (context, index) {
        final loan = records[index];
        final canManage =
            _canManageApproval ||
            Globals.userDetails?.admin == true ||
            Globals.userDetails?.adminAdvocate == true;
        final isPending = loan.status == 'Pending';
        final showActions = showPending && isPending && canManage;
        // Self-service: the owner can edit or delete their own request while
        // it is still pending — the same rule that lets them delete a
        // pending leave in My HR.
        final canEditDelete = widget.isSelfService && isPending;
        return _buildRequestCard(
          context,
          loan,
          onApprove: showActions ? () => _handleApprove(loan) : null,
          onDeny: showActions ? () => _handleDeny(loan) : null,
          onEdit: canEditDelete ? () => _handleEditLoan(loan) : null,
          onDelete: canEditDelete ? () => _handleDeleteLoan(loan) : null,
        );
      },
    );
  }

  /// Ongoing Loan tab: active and approved loans.
  Widget _buildOngoingTabView(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final loans = List<Loan>.from(_ongoingLoans)
      ..sort(
        (a, b) => (b.emiStartMonthYear ?? b.createdAt.toIso8601String())
            .compareTo(a.emiStartMonthYear ?? a.createdAt.toIso8601String()),
      );

    if (loans.isEmpty) {
      return Center(
        child: _buildEmptyState(
          icon: Icons.verified_user_outlined,
          title: 'No ongoing loan is there',
          subtitle: 'This employee currently does not have an active loan.',
          cs: cs,
          textTheme: textTheme,
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: loans.length,
      itemBuilder: (context, index) {
        final loan = loans[index];
        return _buildLoanSummaryCard(
          context,
          loan,
          expandStatement: loans.length == 1,
        );
      },
    );
  }

  /// Settled Loans tab: loans that have been fully repaid.
  Widget _buildSettledTabView(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final loans = List<Loan>.from(_settledLoans)
      ..sort((a, b) => _settledSortKey(b).compareTo(_settledSortKey(a)));

    if (loans.isEmpty) {
      return Center(
        child: _buildEmptyState(
          icon: Icons.check_circle_outline,
          title: 'No settled loans yet',
          subtitle: 'Settled loans will appear here once they are fully paid.',
          cs: cs,
          textTheme: textTheme,
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: loans.length,
      itemBuilder: (context, index) {
        final loan = loans[index];
        return _buildLoanSummaryCard(
          context,
          loan,
          expandStatement: loans.length == 1,
        );
      },
    );
  }

  /// Tab bar header row: tabs on the left, and the pending/history dropdown
  /// on the right when the Request tab is selected.
  Widget _buildTabBarHeader(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: cs.outline.withValues(alpha: 0.8)),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 560;
          final canSeePending =
              _canManageApproval ||
              widget.isSelfService ||
              widget.asBottomSheet;
          final dropdown = SizedBox(
            width: 170,
            child: CustomDropdown<String>(
              value: canSeePending ? _requestView : 'Loan History',
              hintText: 'View',
              validate: false,
              fillColor: cs.outline.withValues(alpha: 0.15),
              items: [
                if (canSeePending)
                  const DropdownMenuItem<String>(
                    value: 'Pending Requests',
                    child: Text('Pending Requests'),
                  ),
                const DropdownMenuItem<String>(
                  value: 'Loan History',
                  child: Text('Loan History'),
                ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _requestView = value);
                }
              },
            ),
          );

          final tabBar = TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            dividerColor: Colors.transparent,
            overlayColor: WidgetStateProperty.all(Colors.transparent),
            labelColor: cs.primary,
            unselectedLabelColor: cs.onSurface.withValues(alpha: 0.6),
            indicatorColor: cs.primary,
            labelStyle: textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            unselectedLabelStyle: textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w500,
            ),
            onTap: (_) => setState(() {}),
            tabs: [
              Tab(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Request'),
                    if (_pendingRequests.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      _buildBadge(
                        label: '${_pendingRequests.length}',
                        color: Colors.orange,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Tab(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Ongoing Loan'),
                    if (_ongoingLoans.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      _buildBadge(
                        label: '${_ongoingLoans.length}',
                        color: Colors.teal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Tab(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Settled Loans'),
                    if (_settledLoans.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      _buildBadge(
                        label: '${_settledLoans.length}',
                        color: Colors.blueGrey,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );

          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                tabBar,
                if (_tabController.index == 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: dropdown,
                    ),
                  ),
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: tabBar),
              if (_tabController.index == 0) ...[
                const SizedBox(width: 12),
                dropdown,
              ],
            ],
          );
        },
      ),
    );
  }

  /// Approves the persisted loan request. The Drift stream moves it from the
  /// pending list into history as soon as the local update succeeds.
  Future<void> _handleApprove(Loan loan) async {
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Approve Loan?',
      message:
          'Are you sure you want to approve ${widget.selectedEmp.name ?? 'this employee'}\'s '
          '${loan.loanTitle ?? 'loan'} request of '
          '${_formatAmount(loan.loanAmount ?? 0)}?',
      confirmText: 'Approve',
      isDestructive: false,
      icon: Icons.check_circle_outline_rounded,
      onConfirm: () {},
    );
    if (confirmed != true || !mounted) return;

    final now = DateTime.now().toUtc();
    // Approval starts repayment, so make sure the monthly EMI is on the row.
    // Requests raised before the EMI was captured at application time (or
    // rows synced without it) would otherwise read back as a zero instalment
    // on the employee's loan card and payroll deduction.
    final tenure = loan.tenureMonths;
    final amount = loan.loanAmount;
    final emiAmount =
        loan.emiAmount ??
        ((tenure != null && tenure > 0 && amount != null && amount > 0)
            ? amount / tenure
            : null);

    // The repayment window is anchored to the approval, not the application:
    // a request can sit in Pending for weeks, so the EMI months captured
    // when the form was submitted are provisional and are re-based here.
    // The first instalment is deducted in the approval month and the last
    // one tenure − 1 months later, so the window still spans exactly the
    // tenure. When the tenure is missing the keys are omitted and whatever
    // is already on the row stays untouched. Local time is used on purpose
    // (not the UTC approval timestamp) so the month key matches the one
    // written at application time.
    String? emiStartMonthYear;
    String? emiEndMonthYear;
    if (tenure != null && tenure > 0) {
      final today = DateTime.now();
      emiStartMonthYear = formatMonthYear(DateTime(today.year, today.month));
      // DateTime normalises month overflow (Dec → Jan of the next year).
      emiEndMonthYear = formatMonthYear(
        DateTime(today.year, today.month + tenure - 1),
      );
    }

    final ops = <SyncOp>[
      SyncOp(
        tableName: 'loan',
        type: SyncType.update,
        description: 'Approved loan request',
        data: {
          'id': loan.id,
          'status': 'Approved',
          'emi_amount': ?emiAmount,
          'emi_start_month_year': ?emiStartMonthYear,
          'emi_end_month_year': ?emiEndMonthYear,
          'approved_or_denied_by_id': Globals.userDetails?.id,
          'approved_or_denied_date': now.toIso8601String(),
          'denied_reason': null,
        },
      ),
    ];

    // Notify the employee that their loan request was approved.
    final approvalNotification = await _buildLoanDecisionNotification(
      loan: loan,
      approved: true,
    );
    if (approvalNotification != null) {
      ops.add(approvalNotification);
    }

    if (!mounted) return;
    await LocalToCloud.syncData(
      context: context,
      popOnSuccess: false,
      ops: ops,
      onPop: () {
        ToastService.show('Loan approved', type: ToastType.success);
      },
    );
  }

  /// Builds the notification SyncOp informing the employee that their loan
  /// request was approved or rejected, so it can be queued together with the
  /// loan update in a single sync batch. Returns null when the employee has
  /// no linked auth account to deliver the notification to.
  Future<SyncOp?> _buildLoanDecisionNotification({
    required Loan loan,
    required bool approved,
    String? rejectReason,
  }) async {
    // 1. First check if auth user ID is present on the selected employee.
    String? employeeAuthId = widget.selectedEmp.userId;

    // 2. If absent, fetch from database by loan.employeeId or widget.selectedEmp.id.
    if (employeeAuthId == null || employeeAuthId.isEmpty) {
      final empId = loan.employeeId ?? widget.selectedEmp.id;
      final db = AppDatabase.instance;
      final userRow = await (db.select(db.appUsers)
            ..where((t) => t.id.equals(empId)))
          .getSingleOrNull();
      employeeAuthId = userRow?.userId;
    }

    if (employeeAuthId == null || employeeAuthId.isEmpty) return null;

    final String text;
    if (approved) {
      text =
          'Your ${loan.loanTitle ?? 'loan'} application of '
          '${_formatAmount(loan.loanAmount ?? 0)} has been approved and sanctioned.';
    } else if (rejectReason == null || rejectReason.isEmpty) {
      text =
          'Your ${loan.loanTitle ?? 'loan'} application of '
          '${_formatAmount(loan.loanAmount ?? 0)} has been rejected.';
    } else {
      text =
          'Your ${loan.loanTitle ?? 'loan'} application has been rejected. '
          'Reason: $rejectReason';
    }

    return SyncOp(
      tableName: 'notifications',
      type: SyncType.insert,
      description: approved
          ? 'Loan approval notification'
          : 'Loan rejection notification',
      data: {
        'id': const Uuid().v4(),
        'title': approved ? 'Loan Sanctioned' : 'Loan Rejected',
        'text': text,
        'route_page': 'my_hr_loan',
        'send_to': [employeeAuthId],
      },
    );
  }

  /// Rejects the persisted loan request and saves the optional reason.
  Future<void> _handleDeny(Loan loan) async {
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Deny Loan'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Reason for denying ${widget.selectedEmp.name ?? 'this employee'}\'s '
              '${loan.loanTitle ?? 'loan'} request:',
              style: Theme.of(ctx).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            TextField(
              selectAllOnFocus: false,
              controller: reasonController,
              autofocus: true,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              inputFormatters: [CapitalizeSentencesFormatter()],
              style: const TextStyle(fontSize: 12),
              decoration: InputDecoration(
                hintText: 'Enter reason (optional)',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, reasonController.text.trim()),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('Deny'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => reasonController.dispose(),
    );

    if (reason == null || !mounted) return;

    final now = DateTime.now().toUtc();
    final ops = <SyncOp>[
      SyncOp(
        tableName: 'loan',
        type: SyncType.update,
        description: 'Rejected loan request',
        data: {
          'id': loan.id,
          'status': 'Rejected',
          'approved_or_denied_by_id': Globals.userDetails?.id,
          'approved_or_denied_date': now.toIso8601String(),
          'denied_reason': reason.isEmpty ? null : reason,
        },
      ),
    ];

    // Notify the employee that their loan request was rejected.
    final rejectionNotification = await _buildLoanDecisionNotification(
      loan: loan,
      approved: false,
      rejectReason: reason,
    );
    if (rejectionNotification != null) {
      ops.add(rejectionNotification);
    }

    if (!mounted) return;
    await LocalToCloud.syncData(
      context: context,
      popOnSuccess: false,
      ops: ops,
      onPop: () {
        ToastService.show('Loan denied', type: ToastType.error);
      },
    );
  }

  /// Opens the Apply-for-Loan form pre-filled with the pending request's
  /// values (self-service edit): saving updates the row in place — the
  /// status and approval fields are untouched. Uses the same presentation
  /// as the New Loan button (bottom sheet when the panel itself is a phone
  /// sheet, side drawer on desktop/web).
  Future<void> _handleEditLoan(Loan loan) async {
    if (!Globals.checkInternetWithToast()) return;
    if (!mounted) return;

    if (widget.asBottomSheet) {
      showApplyForLoanSheet(context, existingLoan: loan);
      return;
    }

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Edit Loan',
      barrierColor: Colors.black.withValues(alpha: 0.4),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: ApplyForLoan(existingLoan: loan),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curvedAnimation = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curvedAnimation),
          child: child,
        );
      },
    );
  }

  /// Deletes the logged-in employee's own pending loan request after a
  /// confirmation. The Drift stream refreshes the Request tab as soon as
  /// the local delete succeeds.
  Future<void> _handleDeleteLoan(Loan loan) async {
    if (!Globals.checkInternetWithToast()) return;
    final confirmed = await ConfirmationDialog.show(
      context: context,
      title: 'Delete Loan Request?',
      message:
          'Are you sure you want to delete this pending loan request? This action cannot be undone.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () {},
    );
    if (confirmed != true || !mounted) return;

    await LocalToCloud.syncData(
      context: context,
      popOnSuccess: false,
      ops: [
        SyncOp(
          tableName: 'loan',
          type: SyncType.delete,
          description: 'Deleted pending loan request',
          data: {'id': loan.id},
        ),
      ],
      onPop: () {
        ToastService.show('Loan request deleted', type: ToastType.success);
      },
    );
  }

  /// Firm loan configuration for the button-level guard: the local row when
  /// present, else the dashboard cache mirror the configuration panel keeps
  /// in sync (it writes straight to Supabase and does not populate the local
  /// Drift table).
  Future<LoanConfiguration?> _loadLoanConfig() async {
    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return DashboardCache.loanConfig;
    try {
      final db = AppDatabase.instance;
      final configs =
          await (db.select(db.loanConfigurations)..where(
                (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
              ))
              .get();
      return configs.isEmpty ? DashboardCache.loanConfig : configs.first;
    } catch (e) {
      debugPrint('Error loading loan configuration: $e');
      return DashboardCache.loanConfig;
    }
  }

  /// Opens the Apply for Loan form in admin mode for the selected employee:
  /// the form shows a read-only employee selector, the created loan arrives
  /// pre-approved, and the employee receives a notification.
  ///
  /// Blocked with a toast when the firm's loan configuration disallows
  /// multiple loans and the employee already has a live loan — the watched
  /// Pending/Ongoing lists are the realtime source of truth here.
  Future<void> _openNewLoanDrawer() async {
    if (!_hasSalary) {
      ToastService.show(
        "Salary is not set, that's why loan cannot be added. First configure salary from the payroll.",
        type: ToastType.error,
      );
      return;
    }
    if (!Globals.checkInternetWithToast()) return;

    final config = await _loadLoanConfig();
    final hasBlockingLoan =
        _ongoingLoans.isNotEmpty || _pendingRequests.isNotEmpty;
    if (config != null &&
        config.multipleLoansAllowed == false &&
        hasBlockingLoan) {
      ToastService.show(
        '${widget.selectedEmp.name ?? 'This employee'} already has an active '
        'loan. Multiple loans are not allowed.',
        type: ToastType.error,
      );
      return;
    }
    if (!mounted) return;

    // Phone (the panel itself is a bottom sheet): present the form as a
    // bottom sheet instead of the desktop end-drawer.
    if (widget.asBottomSheet) {
      showApplyForLoanSheet(context, employee: widget.selectedEmp);
      return;
    }

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'New Loan',
      barrierColor: Colors.black.withValues(alpha: 0.4),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: ApplyForLoan(employee: widget.selectedEmp),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curvedAnimation = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curvedAnimation),
          child: child,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.asBottomSheet)
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 8),
              decoration: BoxDecoration(
                color: cs.onSurfaceVariant.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        // Panel header — mirrors the LeaveDetailsPanel header style.
        // Hidden in summary mode (My HR), where the page has its own header.
        if (widget.showHeader)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: cs.outline.withValues(alpha: 0.8)),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.account_balance_outlined,
                  color: cs.tertiary,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${widget.selectedEmp.name ?? 'Employee'}\'s Loans',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (_hasSalary)
                  ElevatedButton.icon(
                    onPressed: () => _openNewLoanDrawer(),
                    icon: Icon(
                      Icons.add_rounded,
                      size: 18,
                      color: cs.brightness == Brightness.light
                          ? Colors.white
                          : Colors.black,
                    ),
                    label: Text(
                      'New Loan',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: cs.brightness == Brightness.light
                            ? Colors.white
                            : Colors.black,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.brightness == Brightness.light
                          ? Colors.black
                          : Colors.white,
                      foregroundColor: cs.brightness == Brightness.light
                          ? Colors.white
                          : Colors.black,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (!_isSalaryLoaded)
          const Expanded(
            child: Center(child: CircularProgressIndicator()),
          )
        else if (!_hasSalary)
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: _buildSalaryNotSetConfiguredCard(
                Theme.of(context),
                cs,
                textTheme,
              ),
            ),
          )
        else ...[
          _buildTabBarHeader(context),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                _buildRequestTabView(context),
                _buildOngoingTabView(context),
                _buildSettledTabView(context),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSalaryNotSetConfiguredCard(
    ThemeData theme,
    ColorScheme cs,
    TextTheme textTheme,
  ) {
    final empName = widget.selectedEmp.name?.trim();
    final description = widget.isSelfService
        ? "Salary is not set yet, that's why loan cannot be added. First configure salary from the payroll."
        : (empName != null && empName.isNotEmpty)
            ? "Salary is not set for $empName, that's why loan cannot be added. First configure salary from the payroll."
            : "Salary is not set for this employee, that's why loan cannot be added. First configure salary from the payroll.";

    return Container(
      constraints: const BoxConstraints(maxWidth: 480),
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.payments_outlined,
                size: 38,
                color: cs.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Salary not configured',
              textAlign: TextAlign.center,
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              description,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The icon + title + subtitle block shown when a loan section has no
/// records. As a dedicated type, [_sectionBody] can detect it and centre it
/// vertically inside fixed-height cards.
class _LoanEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final ColorScheme cs;
  final TextTheme textTheme;

  const _LoanEmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.cs,
    required this.textTheme,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 44, color: cs.primary.withValues(alpha: 0.25)),
          const SizedBox(height: 12),
          Text(
            title,
            style: textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: textTheme.bodySmall?.copyWith(
              color: cs.onSurface.withValues(alpha: 0.55),
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
