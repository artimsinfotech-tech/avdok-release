import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';

import 'package:drift/drift.dart' hide Column;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../Global/widgets/custom_textfield.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../../People/Holiday_List/Common/holiday_list_shared.dart';

/// Read-only holiday list for the logged-in employee (My HR → Holiday List).
///
/// Mirrors the People → Holiday List page layout exactly, but without the
/// add / edit / delete controls — an employee only needs to see the firm's
/// holidays for a financial year.
class MyHrHolidayListWeb extends StatefulWidget {
  const MyHrHolidayListWeb({super.key});

  @override
  State<MyHrHolidayListWeb> createState() => _MyHrHolidayListWebState();
}

class _MyHrHolidayListWebState extends State<MyHrHolidayListWeb> {
  static const String _tabId = 'my_hr_holiday_list';

  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  late List<String> _financialYears;
  late String _selectedFy;

  /// Holidays for [_selectedFy], kept live by [_setupHolidayStream].
  List<HolidayEntry> _holidays = <HolidayEntry>[];
  StreamSubscription<List<HolidayList>>? _holidaySub;

  @override
  void initState() {
    super.initState();
    _financialYears = buildFinancialYears(Globals.firmDetails?.createdAt);
    _selectedFy = currentFinancialYear();
    _setupHolidayStream();
    selectedTabId.addListener(_handleTabChange);
    if (selectedTabId.value == _tabId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _holidaySub?.cancel();
    selectedTabId.removeListener(_handleTabChange);
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  /// Mirrors the Designation page: when the user navigates to this tab via the
  /// sidebar, the search field grabs focus so they can start typing right away.
  void _handleTabChange() {
    if (selectedTabId.value == _tabId && mounted) {
      Future.delayed(const Duration(milliseconds: 100), () {
        if (mounted && selectedTabId.value == _tabId) {
          _searchFocusNode.requestFocus();
        }
      });
    }
  }

  /// Watches `holiday_list` for the firm, scoped to the selected financial
  /// year (1 Apr → 31 Mar). Re-created whenever the year changes.
  void _setupHolidayStream() {
    _holidaySub?.cancel();

    final firmId = Globals.firmDetails?.id;
    if (firmId == null) {
      setState(() => _holidays = <HolidayEntry>[]);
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

  void _onFyChanged(String fy) {
    if (fy == _selectedFy) return;
    setState(() => _selectedFy = fy);
    _setupHolidayStream();
  }

  DateTime get _today => holidayDayOf(DateTime.now());

  /// A holiday falling today counts as upcoming, not completed.
  bool _isUpcoming(HolidayEntry h) => !holidayDayOf(h.date).isBefore(_today);

  List<HolidayEntry> _holidaysIn(DateTime month) {
    final list = _holidays
        .where((h) => h.date.year == month.year && h.date.month == month.month)
        .where((h) {
          if (_searchQuery.trim().isEmpty) return true;
          final q = _searchQuery.trim().toLowerCase();
          return h.name.toLowerCase().contains(q);
        })
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;

    final today = _today;
    final total = _holidays.length;
    final upcoming = _holidays.where(_isUpcoming).length;
    final completed = total - upcoming;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(cs, textTheme),
          const SizedBox(height: 20),

          // Three standalone stat cards.
          Row(
            children: [
              Expanded(
                child: HolidayStatCard(
                  icon: Icons.event_available_rounded,
                  label: 'Total Holidays',
                  value: '$total',
                  color: cs.primary,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: HolidayStatCard(
                  icon: Icons.upcoming_rounded,
                  label: 'Upcoming',
                  value: '$upcoming',
                  color: cs.tertiary,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: HolidayStatCard(
                  icon: Icons.history_rounded,
                  label: 'Completed',
                  value: '$completed',
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Search and financial-year filter.
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: cs.outline.withValues(alpha: 0.5)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: CustomTextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    hintText: 'Search holidays...',
                    showLeadingIcon: true,
                    leadingIcon: CupertinoIcons.search,
                    fillColor: cs.primary.withValues(alpha: 0.05),
                    onChanged: (value) => setState(() => _searchQuery = value),
                  ),
                ),
                const SizedBox(width: 16),
                SizedBox(
                  width: 250,
                  child: CustomDropdown<String>(
                    value: _selectedFy,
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
                    hintText: 'Financial Year',
                    fillColor: cs.primary.withValues(alpha: 0.05),
                    menuWidth: 250,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),

          if (total == 0) ...[
            HolidayEmptyNotice(canCreate: false, financialYear: _selectedFy),
            const SizedBox(height: 20),
          ],

          // Only the grid view is vertically scrollable.
          Expanded(
            child: SingleChildScrollView(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  int crossAxisCount =
                      (constraints.maxWidth / 380).floor().clamp(1, 99);

                  final displayMonths = _searchQuery.isEmpty
                      ? _fyMonths
                      : _fyMonths
                          .where((m) => _holidaysIn(m).isNotEmpty)
                          .toList();

                  if (displayMonths.isEmpty && _searchQuery.isNotEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 64),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.search_off_rounded,
                              size: 48,
                              color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'No holidays match your search',
                              style: textTheme.titleMedium?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }

                  final List<Widget> rows = [];
                  for (int i = 0; i < displayMonths.length; i += crossAxisCount) {
                    final int end =
                        (i + crossAxisCount).clamp(0, displayMonths.length);
                    final rowMonths = displayMonths.sublist(i, end);

                    rows.add(
                      Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (int j = 0; j < rowMonths.length; j++) ...[
                                Expanded(
                                  child: HolidayMonthCard(
                                    month: rowMonths[j],
                                    holidays: _holidaysIn(rowMonths[j]),
                                    today: today,
                                    // Read-only: no edit or delete.
                                    showEdit: false,
                                    showDelete: false,
                                    pendingApprovalIds: const <String>{},
                                    onEdit: (_) {},
                                    onDelete: (_) {},
                                  ),
                                ),
                                if (j < rowMonths.length - 1)
                                  const SizedBox(width: 24),
                              ],
                              // Filler cells so the last row stays aligned.
                              for (int k = 0;
                                  k < crossAxisCount - rowMonths.length;
                                  k++) ...[
                                const SizedBox(width: 24),
                                const Expanded(child: SizedBox()),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  }

                  return Column(children: rows);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(ColorScheme cs, TextTheme textTheme) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Icon(Icons.celebration_rounded, size: 28, color: cs.primary),
            const SizedBox(width: 12),
            Text(
              'Holiday List',
              style: textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
                letterSpacing: -0.5,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
