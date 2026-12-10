import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

/// Adds [months] calendar months to [date], clamping the day to the target
/// month's length (e.g. 31 Jan + 1 month → 28/29 Feb).
DateTime _addMonths(DateTime date, int months) {
  final total = date.month - 1 + months;
  final year = date.year + total ~/ 12;
  final month = total % 12 + 1;
  final day = math.min(date.day, _daysInMonth(year, month));
  return DateTime(year, month, day);
}

int _daysInMonth(int year, int month) {
  final start = DateTime(year, month, 1);
  final next = month == 12
      ? DateTime(year + 1, 1, 1)
      : DateTime(year, month + 1, 1);
  return next.difference(start).inDays;
}

/// One row of the expandable loan statement.
class LoanStatementEntry {
  final DateTime month;
  final double amount;
  final bool isPaid;
  final double balanceAfter;

  const LoanStatementEntry({
    required this.month,
    required this.amount,
    required this.isPaid,
    required this.balanceAfter,
  });

  factory LoanStatementEntry.fromJson(Map<String, dynamic> json) {
    DateTime parsedMonth = DateTime.now();
    final rawMonth = json['month'] ?? json['date'] ?? json['emi_date'];
    if (rawMonth is String) {
      parsedMonth = DateTime.tryParse(rawMonth) ?? DateTime.now();
    } else if (rawMonth is int) {
      parsedMonth = DateTime.fromMillisecondsSinceEpoch(rawMonth);
    }

    final rawAmount = json['amount'] ?? json['emi'] ?? json['emi_amount'];
    final amount = rawAmount is num
        ? rawAmount.toDouble()
        : double.tryParse(rawAmount?.toString() ?? '') ?? 0.0;

    final rawPaid = json['is_paid'] ?? json['isPaid'] ?? json['paid'];
    final bool isPaid;
    if (rawPaid is bool) {
      isPaid = rawPaid;
    } else if (rawPaid is String) {
      final s = rawPaid.toLowerCase().trim();
      isPaid = s == 'true' || s == 'paid' || s == 'yes' || s == '1';
    } else {
      isPaid = false;
    }

    final rawBalance =
        json['balance_after'] ??
        json['balanceAfter'] ??
        json['balance'] ??
        json['balance_amount'];
    final balanceAfter = rawBalance is num
        ? rawBalance.toDouble()
        : double.tryParse(rawBalance?.toString() ?? '') ?? 0.0;

    return LoanStatementEntry(
      month: parsedMonth,
      amount: amount,
      isPaid: isPaid,
      balanceAfter: balanceAfter,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'month': month.toIso8601String(),
      'amount': amount,
      'is_paid': isPaid,
      'balance_after': balanceAfter,
    };
  }
}

/// Immutable data shown in a [LoanCard].
class LoanCardData {
  final String title;

  /// Active | Pending | Approved | Rejected | Settled
  final String statusLabel;
  final double amount;
  final double balance;
  final double? emi;
  final int tenureMonths;

  /// First EMI month (the month the first instalment is deducted) —
  /// normalized to the first day of that month.
  final DateTime emiStartMonth;

  /// Last EMI month from the loan row (`emi_end_month_year`). Falls back to
  /// [emiStartMonth] + tenure − 1 when absent.
  final DateTime? emiEndMonth;
  final DateTime? settledOn;
  final String note;

  /// Month-by-month EMI statement loaded from the loan's `statement` field.
  final List<LoanStatementEntry> statement;

  const LoanCardData({
    required this.title,
    required this.statusLabel,
    required this.amount,
    required this.balance,
    required this.tenureMonths,
    required this.emiStartMonth,
    this.emi,
    this.emiEndMonth,
    this.settledOn,
    this.note = '',
    this.statement = const [],
  });

  /// Safely parses a JSON-encoded string, Map, or List into a typed list of [LoanStatementEntry].
  static List<LoanStatementEntry> parseStatement(dynamic raw) {
    if (raw == null) return const [];
    try {
      dynamic decoded = raw;
      if (raw is String) {
        final trimmed = raw.trim();
        if (trimmed.isEmpty || trimmed == '[]') return const [];
        decoded = jsonDecode(trimmed);
      }
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map(
              (item) =>
                  LoanStatementEntry.fromJson(Map<String, dynamic>.from(item)),
            )
            .toList();
      }
    } catch (e) {
      debugPrint('Error parsing loan statement: $e');
    }
    return const [];
  }

  /// Last EMI month actually charged — the stored end month, the settlement
  /// month when the loan was settled, or start + tenure − 1 as a fallback.
  DateTime get effectiveEndDate {
    final explicit = emiEndMonth ?? settledOn;
    if (explicit != null) return explicit;
    final lastTenureMonth = tenureMonths > 0 ? tenureMonths - 1 : 0;
    return _addMonths(
      DateTime(emiStartMonth.year, emiStartMonth.month),
      lastTenureMonth,
    );
  }

  double get monthlyEmi =>
      emi ?? (tenureMonths > 0 ? amount / tenureMonths : amount);

  /// Number of EMIs already paid. If statement entries exist, counts the
  /// paid rows; otherwise derived from status and elapsed months.
  int get paidInstallments {
    if (statement.isNotEmpty) {
      return statement.where((e) => e.isPaid).length;
    }
    if (statusLabel == 'Settled') return tenureMonths;
    if (statusLabel == 'Active') {
      final now = DateTime.now();
      final elapsed =
          (now.year - emiStartMonth.year) * 12 +
          now.month -
          emiStartMonth.month;
      if (elapsed < 0) return 0;
      if (elapsed > tenureMonths) return tenureMonths;
      return elapsed;
    }
    return 0;
  }

  double get repaidAmount {
    if (statement.isNotEmpty) {
      final repaid = statement
          .where((e) => e.isPaid)
          .fold<double>(0.0, (sum, e) => sum + e.amount);
      if (repaid < 0) return 0;
      if (repaid > amount) return amount;
      return repaid;
    }
    if (tenureMonths <= 0) return 0;
    final repaid = monthlyEmi * paidInstallments;
    if (repaid < 0) return 0;
    if (repaid > amount) return amount;
    return repaid;
  }

  double get progress {
    final total = statement.isNotEmpty ? statement.length : tenureMonths;
    if (total <= 0) return 0;
    final value = paidInstallments / total;
    if (value < 0) return 0;
    if (value > 1) return 1;
    return value;
  }

  /// Month-by-month EMI statement loaded from the loan's `statement` column.
  List<LoanStatementEntry> buildStatement() {
    return statement;
  }
}

/// Modern loan card used in the Ongoing/Settled loan lists and the Pending
/// Requests / Loan History lists.
///
/// Shows the start → end loan months, key stats, a repayment-schedule graph
/// and an expandable EMI statement. Approve/Deny actions can be attached for
/// pending requests.
class LoanCard extends StatefulWidget {
  final LoanCardData data;
  final VoidCallback? onApprove;
  final VoidCallback? onDeny;

  /// Whether the EMI statement starts expanded (e.g. single-loan lists).
  /// The card re-syncs to this value whenever the parent changes it.
  final bool expandStatement;

  const LoanCard({
    super.key,
    required this.data,
    this.onApprove,
    this.onDeny,
    this.expandStatement = false,
  });

  @override
  State<LoanCard> createState() => _LoanCardState();
}

class _LoanCardState extends State<LoanCard> {
  static final NumberFormat _money = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  );
  static final DateFormat _monthFormat = DateFormat('MMM yyyy');

  bool _statementExpanded = false;

  @override
  void initState() {
    super.initState();
    _statementExpanded = widget.expandStatement;
  }

  @override
  void didUpdateWidget(covariant LoanCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Re-sync when the parent changes the desired expansion (e.g. the list
    // drops to a single loan); manual toggles are preserved while the prop
    // stays constant.
    if (widget.expandStatement != oldWidget.expandStatement) {
      _statementExpanded = widget.expandStatement;
    }
  }

  /// Compact labelled tile used for the EMI-window row at the card's bottom
  /// (first / last deduction month, month + year only).
  Widget _emiWindowTile(
    ColorScheme cs, {
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: cs.tertiary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Color _statusColor(ColorScheme cs) {
    switch (widget.data.statusLabel) {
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

  IconData _statusIcon() {
    switch (widget.data.statusLabel) {
      case 'Active':
        return Icons.trending_up_rounded;
      case 'Settled':
        return Icons.verified_rounded;
      case 'Pending':
        return Icons.hourglass_top_rounded;
      case 'Rejected':
        return Icons.cancel_rounded;
      case 'Approved':
        return Icons.check_circle_rounded;
      default:
        return Icons.credit_card_rounded;
    }
  }

  Widget _chip(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: color.withValues(alpha: 0.75),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w500,
            color: color.withValues(alpha: 0.8),
          ),
        ),
      ],
    );
  }

  Widget _statementSection(
    ColorScheme cs,
    TextTheme textTheme,
    List<LoanStatementEntry> entries,
  ) {
    final paidColor = Colors.green;
    final mutedColor = cs.onSurface.withValues(alpha: 0.45);
    final labelStyle = TextStyle(
      fontSize: 10,
      fontWeight: FontWeight.w700,
      color: mutedColor,
    );

    return AnimatedCrossFade(
      duration: const Duration(milliseconds: 250),
      sizeCurve: Curves.easeOutCubic,
      crossFadeState: _statementExpanded
          ? CrossFadeState.showSecond
          : CrossFadeState.showFirst,
      firstChild: const SizedBox(width: double.infinity),
      secondChild: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Container(
          decoration: BoxDecoration(
            color: cs.outline.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
          ),
          child: entries.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 24,
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.receipt_long_outlined,
                          size: 28,
                          color: mutedColor,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'No statement entries available',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: mutedColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Expanded(child: Text('Month', style: labelStyle)),
                          SizedBox(
                            width: 76,
                            child: Text(
                              'EMI',
                              textAlign: TextAlign.right,
                              style: labelStyle,
                            ),
                          ),
                          SizedBox(
                            width: 96,
                            child: Text(
                              'Balance',
                              textAlign: TextAlign.right,
                              style: labelStyle,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(
                      height: 1,
                      color: cs.outline.withValues(alpha: 0.4),
                    ),
                    for (var i = 0; i < entries.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          indent: 12,
                          endIndent: 12,
                          color: cs.outline.withValues(alpha: 0.25),
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: entries[i].isPaid
                                    ? paidColor
                                    : mutedColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _monthFormat.format(entries[i].month),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: entries[i].isPaid
                                      ? cs.onSurface
                                      : cs.onSurface.withValues(alpha: 0.55),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 76,
                              child: Text(
                                _money.format(entries[i].amount),
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSurface.withValues(alpha: 0.8),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 96,
                              child: Text(
                                _money.format(entries[i].balanceAfter),
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: mutedColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final d = widget.data;
    final entries = d.buildStatement();
    final statusColor = _statusColor(cs);
    final upcomingColor = cs.onSurface.withValues(alpha: 0.12);
    final hasActions = widget.onApprove != null || widget.onDeny != null;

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
          // ── Header: icon tile, title + status, start → end loan month ──
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: statusColor.withValues(alpha: 0.25),
                  ),
                ),
                child: Icon(_statusIcon(), color: statusColor, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            d.title,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: statusColor.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Text(
                            d.statusLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: statusColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(
                          Icons.calendar_month_rounded,
                          size: 12,
                          color: cs.onSurface.withValues(alpha: 0.5),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            'EMI  ${_monthFormat.format(d.emiStartMonth)}'
                            '  →  '
                            '${_monthFormat.format(d.effectiveEndDate)}',
                            style: textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w500,
                              color: cs.onSurface.withValues(alpha: 0.6),
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // ── Key stats ──
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip('Amount', _money.format(d.amount), cs.primary),
              _chip('EMI', _money.format(d.monthlyEmi), Colors.indigo),
              _chip('Balance', _money.format(d.balance), Colors.teal),
              _chip('Tenure', '${d.tenureMonths} mo', Colors.deepOrange),
            ],
          ),
          const SizedBox(height: 14),
          // ── Repayment schedule graph ──
          Row(
            children: [
              Text(
                'Repayment schedule',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface.withValues(alpha: 0.55),
                ),
              ),
              const Spacer(),
              Text(
                '${(d.progress * 100).round()}% · '
                '${_money.format(d.repaidAmount)} of ${_money.format(d.amount)}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: statusColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 56,
            child: CustomPaint(
              painter: _LoanScheduleChart(
                totalCount: d.tenureMonths,
                paidCount: d.paidInstallments,
                paidColor: statusColor,
                upcomingColor: upcomingColor,
                gridColor: cs.outline.withValues(alpha: 0.4),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              _legendDot(statusColor, 'Paid'),
              _legendDot(upcomingColor, 'Upcoming'),
            ],
          ),
          const SizedBox(height: 12),
          // ── EMI window: the first and last deduction month, month + year
          // only (an instalment is charged in a payroll month, not on a day).
          Row(
            children: [
              Expanded(
                child: _emiWindowTile(
                  cs,
                  icon: Icons.event_repeat_rounded,
                  label: 'EMI Start',
                  value: _monthFormat.format(d.emiStartMonth),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _emiWindowTile(
                  cs,
                  icon: Icons.event_available_rounded,
                  label: 'EMI End',
                  value: _monthFormat.format(d.effectiveEndDate),
                ),
              ),
            ],
          ),
          if (d.note.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              d.note,
              style: textTheme.bodySmall?.copyWith(
                color: cs.onSurface.withValues(alpha: 0.65),
              ),
            ),
          ],
          const SizedBox(height: 10),
          // ── Statement toggle ──
          InkWell(
            onTap: () =>
                setState(() => _statementExpanded = !_statementExpanded),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.receipt_long_rounded,
                    size: 16,
                    color: cs.tertiary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Statement',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    entries.isEmpty
                        ? '0 EMIs'
                        : '${entries.length} EMI${entries.length == 1 ? '' : 's'}',
                    style: TextStyle(
                      fontSize: 11,
                      color: cs.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                  const Spacer(),
                  AnimatedRotation(
                    turns: _statementExpanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: cs.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
          ),
          _statementSection(cs, textTheme, entries),
          // ── Approve / Deny actions (pending requests) ──
          if (hasActions) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: ElevatedButton.icon(
                      onPressed: widget.onApprove,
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
                      onPressed: widget.onDeny,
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
}

/// Custom-painted repayment schedule: one bar per EMI month whose height
/// tracks the declining balance, so the chart "melts down" from the full
/// loan amount to zero. Paid months are solid, upcoming months are faint.
class _LoanScheduleChart extends CustomPainter {
  final int totalCount;
  final int paidCount;
  final Color paidColor;
  final Color upcomingColor;
  final Color gridColor;

  const _LoanScheduleChart({
    required this.totalCount,
    required this.paidCount,
    required this.paidColor,
    required this.upcomingColor,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (totalCount <= 0) return;

    final baseY = size.height - 1;
    canvas.drawLine(
      Offset(0, baseY),
      Offset(size.width, baseY),
      Paint()
        ..color = gridColor
        ..strokeWidth = 1,
    );

    final gap = totalCount > 36 ? 1.0 : 2.0;
    final rawBarWidth = (size.width - (totalCount - 1) * gap) / totalCount;
    final barWidth = rawBarWidth.clamp(1.5, 18.0).toDouble();
    final totalWidth = totalCount * barWidth + (totalCount - 1) * gap;
    final startX = (size.width - totalWidth) / 2;
    final radius = Radius.circular(math.min(3.0, barWidth / 2));
    final maxBarHeight = size.height - 6;

    for (var i = 0; i < totalCount; i++) {
      final remainingRatio = 1 - ((i + 1) / totalCount);
      final barHeight = (remainingRatio * maxBarHeight)
          .clamp(2.0, maxBarHeight)
          .toDouble();
      final rect = Rect.fromLTWH(
        startX + i * (barWidth + gap),
        baseY - barHeight,
        barWidth,
        barHeight,
      );
      canvas.drawRRect(
        RRect.fromRectAndCorners(rect, topLeft: radius, topRight: radius),
        Paint()
          ..color = i < paidCount ? paidColor : upcomingColor
          ..style = PaintingStyle.fill,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LoanScheduleChart oldDelegate) {
    return oldDelegate.totalCount != totalCount ||
        oldDelegate.paidCount != paidCount ||
        oldDelegate.paidColor != paidColor ||
        oldDelegate.upcomingColor != upcomingColor ||
        oldDelegate.gridColor != gridColor;
  }
}
