import '../../services/globals.dart';

/// The organization's financial year.
///
/// Every organization picks the month its financial year starts in
/// (`firms.fy_start_month`, 1 = January … 12 = December, default 4 = April)
/// when it is created; it can be changed later in organization settings.
/// A year that starts in April runs 1 Apr 2026 → 31 Mar 2027 and is called
/// "2026-27"; one that starts in January runs 1 Jan 2026 → 31 Dec 2026 and is
/// called "2026".
///
/// A financial year is identified by its *start year* (the calendar year of
/// its first day). All app logic that splits data by financial year (reports,
/// leave, holidays, payroll, invoice numbering, plan limits, …) goes through
/// this class so it follows the organization's setting. Supabase has the same
/// rules in `public.fy_start_month_of` / `public.fy_start_date`.
///
/// GST reports are the one exception: the GST year is fixed by law to
/// April–March, so they use [FinancialYear.gst].
class FinancialYear {
  static const int defaultStartMonth = 4;

  /// Month names, index 0 = January.
  static const List<String> monthNames = [
    'January', 'February', 'March', 'April', 'May', 'June', //
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  static const List<String> monthShortNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// First month of the year (1 = January … 12 = December).
  final int startMonth;

  const FinancialYear(this.startMonth);

  /// The current organization's financial year.
  static FinancialYear get current =>
      FinancialYear(normalizeMonth(Globals.firmDetails?.fyStartMonth));

  /// The statutory GST year (April–March), regardless of the organization.
  static const FinancialYear gst = FinancialYear(4);

  static int normalizeMonth(int? month) =>
      (month != null && month >= 1 && month <= 12) ? month : defaultStartMonth;

  /// True when the year is a single calendar year (starts in January).
  bool get isCalendarYear => startMonth == 1;

  /// Start year of the financial year that contains [date].
  int startYearOf(DateTime date) =>
      date.month >= startMonth ? date.year : date.year - 1;

  /// Start year of the ongoing financial year.
  int get currentStartYear => startYearOf(DateTime.now());

  /// First day of the financial year that starts in [startYear].
  DateTime firstDay(int startYear) => DateTime(startYear, startMonth, 1);

  /// Last day (00:00) of the financial year that starts in [startYear].
  DateTime lastDay(int startYear) => DateTime(startYear + 1, startMonth, 0);

  /// Last moment (23:59:59) of the financial year that starts in [startYear].
  DateTime lastMoment(int startYear) =>
      DateTime(startYear + 1, startMonth, 0, 23, 59, 59);

  /// First day of the next financial year (exclusive end).
  DateTime endExclusive(int startYear) =>
      DateTime(startYear + 1, startMonth, 1);

  /// First day of the financial year that contains [date].
  DateTime startOf(DateTime date) => firstDay(startYearOf(date));

  /// Last day (00:00) of the financial year that contains [date].
  DateTime endOf(DateTime date) => lastDay(startYearOf(date));

  /// Whether [date] falls in the financial year that starts in [startYear].
  bool contains(int startYear, DateTime date) => startYearOf(date) == startYear;

  /// "2026-27" (or "2026" for a January start).
  String label(int startYear) => isCalendarYear
      ? '$startYear'
      : '$startYear-${((startYear + 1) % 100).toString().padLeft(2, '0')}';

  /// "26-27" (or "26" for a January start); [separator] goes between the two
  /// years.
  String shortLabel(int startYear, {String separator = '-'}) {
    String yy(int y) => (y % 100).toString().padLeft(2, '0');
    return isCalendarYear
        ? yy(startYear)
        : '${yy(startYear)}$separator${yy(startYear + 1)}';
  }

  /// "Apr 2026 – Mar 2027" (or "Jan 2026 – Dec 2026").
  String rangeLabel(int startYear) {
    final first = firstDay(startYear);
    final last = lastDay(startYear);
    return '${monthShortNames[first.month - 1]} ${first.year} – '
        '${monthShortNames[last.month - 1]} ${last.year}';
  }

  /// "Apr–Mar" (or "Jan–Dec").
  String get monthsLabel =>
      '${monthShortNames[startMonth - 1]}–${monthShortNames[(startMonth + 10) % 12]}';

  /// Calendar month numbers (1-12) in financial-year order.
  List<int> get monthOrder =>
      List.generate(12, (i) => (startMonth - 1 + i) % 12 + 1);

  /// Calendar month number (1-12) of month [index] (0 = first month).
  int monthAt(int index) => (startMonth - 1 + index) % 12 + 1;

  /// Index (0 = first month … 11 = last) of calendar month [month] (1-12).
  int indexOfMonth(int month) => (month - startMonth + 12) % 12;

  /// First day of month [index] of the year that starts in [startYear].
  DateTime monthStart(int startYear, int index) =>
      DateTime(startYear, startMonth + index, 1);

  /// Month names in financial-year order.
  List<String> get orderedMonthNames =>
      monthOrder.map((m) => monthNames[m - 1]).toList();
  List<String> get orderedMonthShortNames =>
      monthOrder.map((m) => monthShortNames[m - 1]).toList();

  /// Quarters as (label, months label, first index, last index), e.g.
  /// ('Q1', 'Apr–Jun', 0, 2).
  List<(String, String, int, int)> get quarters => List.generate(4, (q) {
    final a = monthShortNames[monthAt(q * 3) - 1];
    final b = monthShortNames[monthAt(q * 3 + 2) - 1];
    return ('Q${q + 1}', '$a–$b', q * 3, q * 3 + 2);
  });
}
