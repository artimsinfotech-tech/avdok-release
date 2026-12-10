import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';

import '../../../../Global/toast/toast_service.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../Common/apply_for_loan.dart';
import '../../../People/Loan/Common/loan_details_panel.dart';

/// My HR → Loan (web).
///
/// Self-service view: the logged-in user sees their own loans through the
/// shared [LoanDetailsPanel] without its header row — the "Ongoing Loan" and
/// "Pending Loan Requests" section cards (each with its view dropdown) side
/// by side, directly on the page with no parent wrapper. Their own pending
/// request is always visible in the Request tab; approve / deny actions
/// still require the loan manage-approval permission.
class MyHrLoanWeb extends StatefulWidget {
  const MyHrLoanWeb({super.key});

  @override
  State<MyHrLoanWeb> createState() => _MyHrLoanWebState();
}

class _MyHrLoanWebState extends State<MyHrLoanWeb> {
  AppUser? _currentAppUser;
  StreamSubscription? _userSub;
  StreamSubscription<PerEmpSalaryData?>? _salarySub;
  bool _hasSalary = false;

  @override
  void initState() {
    super.initState();
    _initStreams();
  }

  @override
  void dispose() {
    _userSub?.cancel();
    _salarySub?.cancel();
    super.dispose();
  }

  void _initStreams() {
    final userId = Globals.userDetails?.id;
    final firmId = Globals.firmDetails?.id;
    if (userId == null) return;
    final db = AppDatabase.instance;
    _userSub =
        (db.select(db.appUsers)
              ..where((u) => u.id.equals(userId))
              ..limit(1))
            .watch()
            .listen((rows) {
              if (mounted && rows.isNotEmpty) {
                setState(() => _currentAppUser = rows.first);
              }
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
                if (mounted) {
                  setState(() {
                    _hasSalary = isEmployeeSalaryConfigured(salaryRow);
                  });
                }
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

  /// Opens the Apply for Loan form as a right-to-left end-drawer, the same
  /// presentation as the Calendar's AddOrEditAppointment drawer. Discarding
  /// unsaved changes is handled by the form's own PopScope.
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

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Apply for Loan',
      barrierColor: Colors.black.withValues(alpha: 0.4),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: ApplyForLoan(
              onCreated: () {
                // The loans list refreshes itself via the drift streams.
              },
            ),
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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    if (_currentAppUser == null) {
      return const Center(child: CircularProgressIndicator());
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.credit_card_rounded,
                size: 28,
                color: colorScheme.primary,
              ),
              const SizedBox(width: 12),
              Text(
                'Loan',
                style: textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.5,
                ),
              ),
              const Spacer(),
              if (_hasSalary)
                ElevatedButton.icon(
                  onPressed: _openApplyLoan,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.add, size: 20),
                  label: const Text(
                    'Apply Loan',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: colorScheme.outline.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: colorScheme.outline.withValues(alpha: 0.8),
                ),
              ),
              child: LoanDetailsPanel(
                selectedEmp: _currentAppUser!,
                showHeader: false,
                isSelfService: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
