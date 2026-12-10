import 'package:drift/drift.dart' hide Column;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../Global/functions/financial_year.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../database/database.dart';
import '../../../../services/globals.dart';
import '../../Invoice/Common/cash_ledger.dart';

/// The pinned "Cash Ledger" entry at the top of the Receipts client list.
/// Tapping it shows only the cash bills (see [CashLedgerView]).
class CashLedgerEntryCard extends StatelessWidget {
  final bool isSelected;
  final VoidCallback onTap;

  const CashLedgerEntryCard({
    super.key,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onTap,
        mouseCursor: SystemMouseCursors.click,
        hoverColor: Colors.transparent,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected
                  ? cs.primary
                  : cs.outline.withValues(alpha: 0.8),
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.payments_rounded, color: cs.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      CashLedger.name,
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Cash bills raised without a client',
                      style: tt.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Every cash bill raised on the Cash Ledger (no client, Cash sale), with the
/// subject entered when it was made, so it can be traced back later.
class CashLedgerView extends StatefulWidget {
  const CashLedgerView({super.key});

  @override
  State<CashLedgerView> createState() => _CashLedgerViewState();
}

class _CashLedgerViewState extends State<CashLedgerView> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  /// Selected financial year, short form (e.g. "26-27"); null = all years.
  String? _fy = _fyOf(DateTime.now());

  static String _fyOf(DateTime d) {
    final fy = FinancialYear.current;
    return fy.shortLabel(fy.startYearOf(d));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Stream<List<Invoice>> _watch() {
    final db = AppDatabase.instance;
    final query = db.select(db.invoices)
      ..where((t) => t.rowDeleted.equals(false))
      ..where((t) => t.clientId.isNull())
      ..where((t) => t.saleType.equals(CashLedger.saleType))
      ..orderBy([
        (t) => OrderingTerm.desc(t.invoiceDate),
        (t) => OrderingTerm.desc(t.createdAt),
      ]);
    final firmId = Globals.firmDetails?.id;
    if (firmId != null) query.where((t) => t.firmId.equals(firmId));
    return query.watch();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return StreamBuilder<List<Invoice>>(
      stream: _watch(),
      builder: (context, snapshot) {
        final all = snapshot.data ?? const <Invoice>[];

        final years = <String>{_fyOf(DateTime.now())};
        for (final i in all) {
          years.add(_fyOf(i.invoiceDate ?? i.createdAt));
        }
        final fyList = years.toList()..sort((a, b) => b.compareTo(a));

        final q = _query.trim().toLowerCase();
        final shown = all.where((i) {
          if (_fy != null && _fyOf(i.invoiceDate ?? i.createdAt) != _fy) {
            return false;
          }
          if (q.isEmpty) return true;
          return (i.invoiceNumber ?? '').toLowerCase().contains(q) ||
              (i.subject ?? '').toLowerCase().contains(q);
        }).toList();

        final total = shown.fold<double>(0, (sum, i) => sum + (i.grandTotal ?? 0));
        final money = NumberFormat('#,##,##0.00');

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.payments_rounded, color: cs.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    CashLedger.name,
                    style: tt.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 125),
                  child: CustomDropdown<String?>(
                    value: _fy,
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All years'),
                      ),
                      ...fyList.map(
                        (fy) => DropdownMenuItem<String?>(
                          value: fy,
                          child: Text('FY $fy'),
                        ),
                      ),
                    ],
                    onChanged: (v) => setState(() => _fy = v),
                    hintText: 'Financial Year',
                    validate: false,
                    isRequired: false,
                    menuMaxHeight: 280,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: _metric(
                    context,
                    'Cash Received',
                    '₹${money.format(total)}',
                    Colors.green,
                    Icons.check_circle_outline_rounded,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _metric(
                    context,
                    'Bills',
                    '${shown.length}',
                    Colors.blue,
                    Icons.receipt_long_outlined,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _search,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: 'Search by invoice number or subject...',
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
                filled: true,
                fillColor: cs.primary.withValues(alpha: 0.05),
              ),
            ),
            const SizedBox(height: 16),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: Text(
                    snapshot.connectionState == ConnectionState.waiting
                        ? 'Loading...'
                        : 'No cash bills found',
                    style: tt.bodyMedium?.copyWith(
                      color: cs.primary.withValues(alpha: 0.4),
                    ),
                  ),
                ),
              )
            else
              for (final inv in shown) _billRow(context, inv, money),
          ],
        );
      },
    );
  }

  Widget _metric(
    BuildContext context,
    String title,
    String value,
    Color color,
    IconData icon,
  ) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outline.withValues(alpha: 0.8)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: tt.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: tt.bodyLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _billRow(BuildContext context, Invoice inv, NumberFormat money) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final date = inv.invoiceDate ?? inv.createdAt;
    final subject = (inv.subject ?? '').trim();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outline.withValues(alpha: 0.8)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      inv.invoiceNumber ?? 'No number',
                      style: tt.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      DateFormat('dd/MM/yyyy').format(date),
                      style: tt.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
                if (subject.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(subject, style: tt.bodyMedium),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '₹${money.format(inv.grandTotal ?? 0)}',
            style: tt.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: Colors.green,
            ),
          ),
        ],
      ),
    );
  }
}
