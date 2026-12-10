import 'package:material_ui/material_ui.dart';

/// One report in the Reports list (wide layout). Global search lists these
/// too, so keep the ids in sync with `ReportsWeb`'s report switch.
class ReportHead {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;

  const ReportHead({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
  });
}

/// The reports, in the order of the Reports list. The GST reports live in
/// `kGstSections` and are only offered to firms with a GST number.
const List<ReportHead> kReportHeads = [
  ReportHead(
    id: 'general_ledger',
    title: 'General Ledger',
    subtitle: 'All financial transactions',
    icon: Icons.book_rounded,
  ),
  ReportHead(
    id: 'sales_analysis',
    title: 'Sales Analysis',
    subtitle: 'Revenue & invoice trends',
    icon: Icons.trending_up_rounded,
  ),
  ReportHead(
    id: 'expense_report',
    title: 'Expense Report',
    subtitle: 'Expenses by category',
    icon: Icons.money_off_rounded,
  ),
  ReportHead(
    id: 'cash_flow',
    title: 'Cash Flow Statement',
    subtitle: 'Inflows & outflows',
    icon: Icons.water_drop_rounded,
  ),
  ReportHead(
    id: 'profit_loss',
    title: 'Profit & Loss',
    subtitle: 'Income vs expenses',
    icon: Icons.account_balance_wallet_rounded,
  ),
  ReportHead(
    id: 'attendance',
    title: 'Attendance',
    subtitle: 'Employee attendance records',
    icon: Icons.calendar_month_rounded,
  ),
  ReportHead(
    id: 'leave',
    title: 'Leave',
    subtitle: 'Leave balances & history',
    icon: Icons.beach_access_rounded,
  ),
];
