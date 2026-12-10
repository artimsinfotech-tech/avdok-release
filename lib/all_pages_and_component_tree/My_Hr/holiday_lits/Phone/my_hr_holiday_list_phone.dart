import 'package:avdok/Global/functions/financial_year.dart';
import 'package:avdok/Global/widgets/app_back_button.dart';
import 'package:avdok/Global/widgets/phone_scaffold.dart';
import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';

import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../../People/Holiday_List/Common/holiday_list_shared.dart';

/// Phone layout for My HR ▸ Holiday List.
///
/// Read-only mirror of the `MyHrHolidayListWeb` page: the firm's holidays for a
/// financial year (1 Apr → 31 Mar), grouped month by month, with a compact
/// summary strip on top. An employee only views this list, so there is no
/// create / edit / delete path, no permission lookup and no approval logic.
class MyHrHolidayListPhone extends StatefulWidget {
  const MyHrHolidayListPhone({super.key});

  @override
  State<MyHrHolidayListPhone> createState() => _MyHrHolidayListPhoneState();
}

class _MyHrHolidayListPhoneState extends State<MyHrHolidayListPhone> {
  late List<String> _financialYears;
  late String _selectedFy;

  /// Holidays for [_selectedFy], kept live by [_setupHolidayStream].
  List<HolidayEntry> _holidays = <HolidayEntry>[];
  StreamSubscription<List<HolidayList>>? _holidaySub;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _financialYears = buildFinancialYears(Globals.firmDetails?.createdAt);
    _selectedFy = currentFinancialYear();
    _setupHolidayStream();
  }

  @override
  void dispose() {
    _holidaySub?.cancel();
    super.dispose();
  }

  /// Watches `holiday_list` for the firm, scoped to the selected financial
  /// year (1 Apr → 31 Mar). Re-created whenever the year changes.
  void _setupHolidayStream() {
    _holidaySub?.cancel();

    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      setState(() {
        _holidays = <HolidayEntry>[];
        _isLoading = false;
      });
      return;
    }

    final db = AppDatabase.instance;
    final first = FinancialYear.current.firstDay(_fyStartYear);
    final last = FinancialYear.current.lastDay(_fyStartYear);

    final query = db.select(db.holidayLists)
      ..where(
        (t) =>
            t.firmId.equals(firmId) &
            t.rowDeleted.equals(false) &
            t.holidayDate.isBetweenValues(first, last),
      )
      ..orderBy([(t) => OrderingTerm.asc(t.holidayDate)]);

    _holidaySub = query.watch().listen((rows) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _holidays = [
          for (final row in rows)
            if (row.holidayDate != null)
              HolidayEntry(
                id: row.id,
                name: row.holidayDetails ?? '',
                date: row.holidayDate!,
              ),
        ];
      });
    });
  }

  int get _fyStartYear => financialYearStart(_selectedFy);

  List<DateTime> get _fyMonths => financialYearMonths(_fyStartYear);

  DateTime get _today => holidayDayOf(DateTime.now());

  /// A holiday falling today counts as upcoming, not completed.
  bool _isUpcoming(HolidayEntry h) => !holidayDayOf(h.date).isBefore(_today);

  void _onFyChanged(String fy) {
    if (fy == _selectedFy) return;
    setState(() {
      _selectedFy = fy;
      _isLoading = true;
    });
    _setupHolidayStream();
  }

  List<HolidayEntry> _holidaysIn(DateTime month) {
    final list = _holidays
        .where((h) => h.date.year == month.year && h.date.month == month.month)
        .toList();
    list.sort((a, b) => a.date.compareTo(b.date));
    return list;
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;

    final today = _today;
    final total = _holidays.length;
    final upcoming = _holidays.where(_isUpcoming).length;
    final completed = total - upcoming;

    return PhoneScaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surface,
        elevation: 0,
        leading: const AppBackButton(iconSize: 20),
        title: Align(
          alignment: Alignment.centerRight,
          child: Text(
            'Holiday List',
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: cs.onSurface,
            ),
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              children: [
                // Three standalone stat cards. No `stretch` here: inside a
                // ListView the incoming height is unbounded, and stretching
                // would force an infinite-height constraint on the cards.
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: HolidayStatCard(
                        icon: Icons.event_available_rounded,
                        label: 'Total',
                        value: '$total',
                        color: cs.primary,
                        compact: true,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: HolidayStatCard(
                        icon: Icons.upcoming_rounded,
                        label: 'Upcoming',
                        value: '$upcoming',
                        color: cs.tertiary,
                        compact: true,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: HolidayStatCard(
                        icon: Icons.history_rounded,
                        label: 'Completed',
                        value: '$completed',
                        color: cs.onSurfaceVariant,
                        compact: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Financial year selector: fixed width, pinned to the right.
                Align(
                  alignment: Alignment.centerRight,
                  child: SizedBox(
                    width: 170,
                    child: CustomDropdown<String>(
                      value: _selectedFy,
                      hintText: 'Financial Year',
                      validate: false,
                      isRequired: false,
                      items: _financialYears
                          .map(
                            (fy) => DropdownMenuItem<String>(
                              value: fy,
                              child: Text('FY $fy'),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) _onFyChanged(v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                if (total == 0) ...[
                  HolidayEmptyNotice(
                    canCreate: false,
                    financialYear: _selectedFy,
                  ),
                  const SizedBox(height: 16),
                ],

                // Every month of the financial year, in FY order, as one
                // full-width card per row so nothing overflows on a phone.
                for (final month in _fyMonths)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: HolidayMonthCard(
                      month: month,
                      holidays: _holidaysIn(month),
                      today: today,
                      showEdit: false,
                      showDelete: false,
                      pendingApprovalIds: const <String>{},
                      onEdit: _noop,
                      onDelete: _noop,
                    ),
                  ),
              ],
            ),
    );
  }

  /// Read-only page: the month card still requires row callbacks, so both
  /// point at a no-op. With showEdit/showDelete false they are never invoked.
  static void _noop(HolidayEntry _) {}
}
