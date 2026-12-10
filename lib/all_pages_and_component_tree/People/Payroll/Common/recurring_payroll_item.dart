/// Converts a [DateTime] to 'yyyy-MM' string format (e.g. '2026-04') for
/// storing in Drift and Supabase databases.
String formatMonthYear(DateTime dt) =>
    '${dt.year}-${dt.month.toString().padLeft(2, '0')}';

/// Robustly parses any month-year representation ('yyyy-MM', 'MM/yyyy', or
/// full date/timestamp) into a [DateTime] normalized to the first day of that
/// month. Returns null if [value] is null or empty.
DateTime? parseMonthYear(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return DateTime(value.year, value.month);
  final str = value.toString().trim();
  if (str.isEmpty) return null;
  // Format: 'yyyy-MM' (e.g. '2026-04')
  if (RegExp(r'^\d{4}-\d{1,2}$').hasMatch(str)) {
    final parts = str.split('-');
    return DateTime(int.parse(parts[0]), int.parse(parts[1]));
  }
  // Format: 'MM/yyyy' or 'M/yyyy' (e.g. '04/2026')
  if (RegExp(r'^\d{1,2}/\d{4}$').hasMatch(str)) {
    final parts = str.split('/');
    return DateTime(int.parse(parts[1]), int.parse(parts[0]));
  }
  final dt = DateTime.tryParse(str.length == 7 ? '$str-01' : str);
  if (dt != null) return DateTime(dt.year, dt.month);
  return null;
}

/// A recurring, non-salary payroll line item used by the Other Addition and
/// Other Deductions tabs of the payroll details panel.
///
/// Additions are extra amounts paid to the employee on top of the salary
/// structure (allowances, incentives, reimbursements); deductions are amounts
/// withheld from the payout (advance recovery, asset retention, premiums).
class RecurringPayrollItem {
  final String id;
  final String name;
  final double amount;

  /// First payroll month this item applies from, normalized to the first day
  /// of that month.
  final DateTime startMonth;

  /// Last payroll month this item applies until, normalized to the first day
  /// of that month; null means ongoing with no fixed end month.
  final DateTime? endMonth;
  final String frequency;
  final String status;
  final String category;
  final String description;

  const RecurringPayrollItem({
    required this.id,
    required this.name,
    required this.amount,
    required this.startMonth,
    this.endMonth,
    this.frequency = 'Monthly',
    this.status = 'Active',
    required this.category,
    required this.description,
  });

  /// 'yyyy-MM' representation of the start month for database storage.
  String get startMonthKey => formatMonthYear(startMonth);

  /// 'yyyy-MM' representation of the end month for database storage, or null when ongoing.
  String? get endMonthKey =>
      endMonth == null ? null : formatMonthYear(endMonth!);

  RecurringPayrollItem copyWith({
    String? id,
    String? name,
    double? amount,
    DateTime? startMonth,
    DateTime? endMonth,
    String? frequency,
    String? status,
    String? category,
    String? description,
  }) {
    return RecurringPayrollItem(
      id: id ?? this.id,
      name: name ?? this.name,
      amount: amount ?? this.amount,
      startMonth: startMonth ?? this.startMonth,
      endMonth: endMonth ?? this.endMonth,
      frequency: frequency ?? this.frequency,
      status: status ?? this.status,
      category: category ?? this.category,
      description: description ?? this.description,
    );
  }
}
