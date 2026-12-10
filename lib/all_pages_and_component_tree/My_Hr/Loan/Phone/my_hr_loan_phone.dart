import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';

import '../../../../Global/toast/toast_service.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../../People/Loan/Common/loan_details_panel.dart';
import '../Common/apply_for_loan.dart';

/// Phone version of `MyHrLoanWeb`.
///
/// Self-service view: the logged-in employee sees their own loans through the
/// shared [LoanDetailsPanel] (Request / Ongoing Loan / Settled Loans tabs)
/// without its header row, plus an "Apply Loan" FAB that carries the same
/// multiple-loan guard as the web page. Their own pending request is always
/// visible in the Request tab; approve / deny actions still require the loan
/// manage-approval permission.
class MyHrLoanPhone extends StatefulWidget {
  const MyHrLoanPhone({super.key});

  @override
  State<MyHrLoanPhone> createState() => _MyHrLoanPhoneState();
}

class _MyHrLoanPhoneState extends State<MyHrLoanPhone> {
  AppUser? _currentAppUser;
  bool _userLoaded = false;
  StreamSubscription<List<AppUser>>? _userSub;
  StreamSubscription<PerEmpSalaryData?>? _salarySub;
  bool _hasSalary = false;

  @override
  void initState() {
    super.initState();
    _initUserStream();
  }

  @override
  void dispose() {
    _userSub?.cancel();
    _salarySub?.cancel();
    super.dispose();
  }

  void _initUserStream() {
    final userId = Globals.userDetails?.id;
    final firmId = Globals.firmDetails?.id;
    if (userId == null) {
      _userLoaded = true;
      return;
    }
    final db = AppDatabase.instance;
    _userSub = (db.select(db.appUsers)
          ..where((u) => u.id.equals(userId))
          ..limit(1))
        .watch()
        .listen((rows) {
      if (!mounted) return;
      setState(() {
        _userLoaded = true;
        if (rows.isNotEmpty) _currentAppUser = rows.first;
      });
    });

    if (firmId != null) {
      _salarySub?.cancel();
      _salarySub =
          (db.select(db.perEmpSalary)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(userId) &
                    t.rowDeleted.equals(false),
              ))
              .watchSingleOrNull()
              .listen((salaryRow) {
                if (!mounted) return;
                setState(() {
                  _hasSalary = isEmployeeSalaryConfigured(salaryRow);
                });
              });
    }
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

  /// Opens the Apply for Loan form as a full-height modal bottom sheet.
  /// Discarding unsaved changes is handled by the form's own PopScope.
  ///
  /// Blocked with a toast when the firm's loan configuration disallows
  /// multiple loans and the logged-in user already has a live loan.
  Future<void> _openApplyLoan() async {
    if (!_hasSalary) {
      ToastService.show(
        "Salary is not set yet, that's why loan cannot be added. First configure salary from the payroll.",
        type: ToastType.error,
      );
      return;
    }
    if (!Globals.checkInternetWithToast()) return;

    final firmId = Globals.firmDetails?.id;
    final userId = Globals.userDetails?.id;
    final config = await _loadLoanConfig();
    if (firmId != null &&
        userId != null &&
        config != null &&
        config.multipleLoansAllowed == false) {
      final db = AppDatabase.instance;
      final myLoans =
          await (db.select(db.loans)..where(
                (t) =>
                    t.firmId.equals(firmId) &
                    t.employeeId.equals(userId) &
                    t.rowDeleted.equals(false),
              ))
              .get();
      final hasBlockingLoan = myLoans.any(
        (loan) =>
            loan.status == 'Pending' ||
            loan.status == 'Approved' ||
            loan.status == 'Active',
      );
      if (hasBlockingLoan) {
        ToastService.show(
          'You already have an active loan. Multiple loans are not allowed.',
          type: ToastType.error,
        );
        return;
      }
    }
    if (!mounted) return;

    showApplyForLoanSheet(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;

    return PhoneScaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        elevation: 0,
        leading: const AppBackButton(iconSize: 20),
        // Same header treatment as My Leave.
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'My Loan',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
          ),
        ),
      ),
      floatingActionButton: _hasSalary
          ? FloatingActionButton.extended(
              onPressed: _openApplyLoan,
              backgroundColor: cs.primary,
              foregroundColor: cs.onPrimary,
              icon: const Icon(Icons.add, size: 20),
              label: const Text(
                'Apply Loan',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            )
          : null,
      body: _buildBody(cs, textTheme),
    );
  }

  Widget _buildBody(ColorScheme cs, TextTheme textTheme) {
    if (Globals.userDetails?.id == null) {
      return _emptyState(
        cs,
        textTheme,
        icon: Icons.person_off_outlined,
        message: 'No signed-in employee found',
      );
    }
    if (!_userLoaded && _currentAppUser == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_currentAppUser == null) {
      return _emptyState(
        cs,
        textTheme,
        icon: Icons.badge_outlined,
        message: 'Your employee profile is not available yet',
      );
    }

    // The panel owns the Request / Ongoing Loan / Settled Loans tabs and
    // streams the logged-in employee's loans from the local Drift table.
    // isSelfService keeps their own pending request visible in the Request
    // tab without needing the manage-approval permission.
    return SafeArea(
      child: LoanDetailsPanel(
        selectedEmp: _currentAppUser!,
        showHeader: false,
        isSelfService: true,
      ),
    );
  }

  Widget _emptyState(
    ColorScheme cs,
    TextTheme textTheme, {
    required IconData icon,
    required String message,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 44, color: cs.onSurface.withValues(alpha: 0.2)),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
