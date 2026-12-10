import 'package:drift/drift.dart';

import '../../../../database/database.dart';
import '../../../../Global/functions/financial_year.dart';

/// How invoice numbers are built, e.g. `INV-26-27-0001` or `SB/0023`.
///
/// Only the part before the running number is configurable (Invoice Settings
/// → Invoice Number). The running number is auto-incremented (the user can
/// never edit it) and zero-padded to at least [minDigits] digits; bigger
/// numbers simply use more digits (`0001`, `0023`, `1234`, `50567`).
///
/// The financial year is only ever shown in the short form, written either
/// `26-27` or `26/27` ([fySeparator]); `26` when the year starts in January.
/// It is independent of the main [separator], so `INV/26-27/0001` is possible.
///
/// The running number is ONE continuous counter per firm: the next invoice
/// is always the highest running number already used by any of the firm's
/// invoices plus 1, whatever prefix, separator or financial-year format those
/// older invoices were saved with, and whatever the new invoice's date is.
/// Changing the prefix or format therefore never restarts the count
/// (`INV-26-27-0004` followed by a switch to `SB/` gives `SB/0005`).
///
/// One definition shared by the settings screen, the live preview and the
/// web/phone bill screens so they always agree.
class InvoiceNumberFormat {
  static const String defaultPrefix = 'INV';
  static const int maxPrefixLength = 4;

  /// The running number is zero-padded to at least this many digits.
  static const int minDigits = 4;

  static const String defaultSeparator = '-';
  static const List<String> separators = ['-', '/'];

  /// What goes between the two years: `26-27` or `26/27`.
  static const String defaultFySeparator = '-';
  static const List<String> fySeparators = ['-', '/'];

  /// Value stored in `invoice_number_fy_format` for [fySeparator].
  static String fyFormatOf(String fySeparator) =>
      fySeparator == '/' ? 'YY/YY' : 'YY-YY';

  /// Ready-made formats offered as chips. The prefix is kept as the user set
  /// it; a preset only sets the separators and whether the year is shown.
  static const List<InvoiceNumberFormat> presets = [
    InvoiceNumberFormat(), // INV-26-27-0001
    InvoiceNumberFormat(separator: '/', fySeparator: '/'), // INV/26/27/0001
    InvoiceNumberFormat(separator: '/'), // INV/26-27/0001
    InvoiceNumberFormat(showFy: false), // INV-0001
    InvoiceNumberFormat(separator: '/', showFy: false), // INV/0001
  ];

  final String prefix;
  final String separator;
  final bool showFy;
  final String fySeparator;

  const InvoiceNumberFormat({
    this.prefix = defaultPrefix,
    this.separator = defaultSeparator,
    this.showFy = true,
    this.fySeparator = defaultFySeparator,
  });

  /// `invoice_number_fy_format` as stored.
  String get fyFormat => fyFormatOf(fySeparator);

  /// The firm's saved format (defaults for missing or invalid values).
  factory InvoiceNumberFormat.fromSettings(InvoiceSetting? s) {
    final prefix = sanitizePrefix(s?.invoiceNumberPrefix ?? '');
    final sep = s?.invoiceNumberSeparator;
    return InvoiceNumberFormat(
      prefix: prefix.isEmpty ? defaultPrefix : prefix,
      separator: separators.contains(sep) ? sep! : defaultSeparator,
      showFy: s?.invoiceNumberShowFy ?? true,
      fySeparator: s?.invoiceNumberFyFormat == 'YY/YY' ? '/' : '-',
    );
  }

  InvoiceNumberFormat copyWith({
    String? prefix,
    String? separator,
    bool? showFy,
    String? fySeparator,
  }) => InvoiceNumberFormat(
    prefix: prefix ?? this.prefix,
    separator: separator ?? this.separator,
    showFy: showFy ?? this.showFy,
    fySeparator: fySeparator ?? this.fySeparator,
  );

  /// Same separators and year setting (prefix ignored); used to highlight the
  /// selected preset.
  bool sameShapeAs(InvoiceNumberFormat o) =>
      separator == o.separator &&
      showFy == o.showFy &&
      (!showFy || fySeparator == o.fySeparator);

  /// Upper-case letters and digits only, at most [maxPrefixLength].
  static String sanitizePrefix(String raw) {
    final clean = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    return clean.length > maxPrefixLength
        ? clean.substring(0, maxPrefixLength)
        : clean;
  }

  /// The organization's financial year of [date], short form: `26-27` or
  /// `26/27` ([fySeparator]); `26` for a January start.
  String fyLabel(DateTime date) {
    final fy = FinancialYear.current;
    return fy.shortLabel(fy.startYearOf(date), separator: fySeparator);
  }

  /// Everything before the running number, e.g. `INV-25-26-`.
  String seriesPrefix(DateTime date) => showFy
      ? '$prefix$separator${fyLabel(date)}$separator'
      : '$prefix$separator';

  String format(DateTime date, int number) =>
      '${seriesPrefix(date)}${number.toString().padLeft(minDigits, '0')}';

  /// The running number at the end of [invoiceNumber], whatever prefix,
  /// separator or financial-year format it was saved with (`INV-26-27-0004`,
  /// `SB/0023`, `INV-007` all work); null when it does not end in digits.
  static int? sequenceOf(String? invoiceNumber) {
    if (invoiceNumber == null) return null;
    final m = RegExp(r'(?:^|[^0-9])(\d+)$').firstMatch(invoiceNumber.trim());
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// Highest running number used in [invoiceNumbers].
  static int maxSequence(Iterable<String?> invoiceNumbers) {
    var max = 0;
    for (final n in invoiceNumbers) {
      final s = sequenceOf(n);
      if (s != null && s > max) max = s;
    }
    return max;
  }

  /// All live invoices of [firmId]; the counter is shared by every format and
  /// date, so nothing is narrowed by prefix or financial year.
  static SimpleSelectStatement<$InvoicesTable, Invoice> seriesQuery(
    AppDatabase db,
    String? firmId,
  ) {
    final q = db.select(db.invoices)..where((t) => t.rowDeleted.equals(false));
    if (firmId != null) q.where((t) => t.firmId.equals(firmId));
    return q;
  }

  /// The next free running number: last used number + 1.
  static Future<int> nextSequence(AppDatabase db, String? firmId) async {
    final rows = await seriesQuery(db, firmId).get();
    return maxSequence(rows.map((r) => r.invoiceNumber)) + 1;
  }

  /// The firm's saved format, or the default when there is none yet.
  static Future<InvoiceNumberFormat> load(String? firmId) async {
    if (firmId == null) return const InvoiceNumberFormat();
    try {
      final db = AppDatabase.instance;
      final s =
          await (db.select(db.invoiceSettings)
                ..where(
                  (t) => t.firmId.equals(firmId) & t.rowDeleted.equals(false),
                )
                ..limit(1))
              .getSingleOrNull();
      return InvoiceNumberFormat.fromSettings(s);
    } catch (_) {
      return const InvoiceNumberFormat();
    }
  }
}
