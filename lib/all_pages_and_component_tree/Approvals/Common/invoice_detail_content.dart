import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:drift/drift.dart' hide Column;
import '../../../database/database.dart';
import '../../Accounts/Invoice/Common/cash_ledger.dart';
import '../../Accounts/Invoice/Common/invoice_reference_details.dart';

/// Builds a rich, invoice-style card UI for approvals.
/// Mirrors the [CaseDetailContent] pattern:
///   • Header  — invoice number badge, date, client name
///   • Middle  — line-item table (name, qty, rate, discount, line total)
///   • Bottom  — financial summary (subtotal, discount, TDS, grand total)
class InvoiceDetailContent extends StatefulWidget {
  final Map<String, dynamic> data;
  final Map<String, dynamic>? oldData; // For change-highlighting in update mode
  final String? approvalStatus;
  final String? approvalType;
  final bool isNewPanel;

  const InvoiceDetailContent({
    super.key,
    required this.data,
    this.oldData,
    this.approvalStatus,
    this.approvalType,
    this.isNewPanel = false,
  });

  @override
  State<InvoiceDetailContent> createState() => _InvoiceDetailContentState();
}

class _InvoiceDetailContentState extends State<InvoiceDetailContent> {
  String? _clientName;
  final Map<String, String> _serviceNames = {};

  @override
  void initState() {
    super.initState();
    _loadClientName();
    _loadServiceNames();
  }

  Future<void> _loadClientName() async {
    // Prefer the raw UUID preserved by UuidResolver; fall back to client_id
    final clientId = (widget.data['client_id_raw'] ?? widget.data['client_id'])
        ?.toString();
    if (clientId == null || clientId.isEmpty) return;

    // If client_id was already resolved to a name (not a UUID), use it directly
    final uuidRegex = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      caseSensitive: false,
    );
    if (!uuidRegex.hasMatch(clientId)) {
      if (mounted) setState(() => _clientName = clientId);
      return;
    }

    try {
      final result = await AppDatabase.instance
          .customSelect(
            'SELECT name FROM clients WHERE id = ?',
            variables: [Variable.withString(clientId)],
          )
          .getSingleOrNull();
      if (result != null && mounted) {
        setState(() => _clientName = result.data['name'] as String?);
      }
    } catch (_) {}
  }

  Future<void> _loadServiceNames() async {
    final uuidRegex = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      caseSensitive: false,
    );
    final items = _parseItems();
    for (final item in items) {
      final serviceId = item['id']?.toString();
      if (serviceId == null || serviceId.isEmpty) continue;
      if (!uuidRegex.hasMatch(serviceId)) continue; // Already a name, skip
      try {
        final result = await AppDatabase.instance
            .customSelect(
              'SELECT service_name FROM services WHERE id = ?',
              variables: [Variable.withString(serviceId)],
            )
            .getSingleOrNull();
        if (result != null && mounted) {
          _serviceNames[serviceId] =
              result.data['service_name'] as String? ?? '';
        }
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  bool _isFieldChanged(String key) {
    if (widget.oldData == null) return false;
    return widget.data[key]?.toString() != widget.oldData![key]?.toString();
  }

  /// Parses the `items` field — it can be a JSON string or already a List.
  List<Map<String, dynamic>> _parseItems() {
    return _parseItemsFrom(widget.data);
  }

  /// Parses the `items` field from a specific data source.
  List<Map<String, dynamic>> _parseItemsFrom(Map<String, dynamic> source) {
    final raw = source['items'];
    if (raw == null) return [];
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    } catch (_) {}
    return [];
  }

  /// Parses the `items` field from [oldData] for comparison.
  List<Map<String, dynamic>> _parseOldItems() {
    if (widget.oldData == null) return [];
    return _parseItemsFrom(widget.oldData!);
  }

  /// Formats a date string / ISO timestamp into dd/MM/yyyy.
  String _formatDate(dynamic value) {
    if (value == null) return 'N/A';
    if (value is DateTime) {
      return DateFormat('dd/MM/yyyy').format(value);
    }
    if (value is String && value.isNotEmpty) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return DateFormat('dd/MM/yyyy').format(parsed);
    }
    return value.toString();
  }

  /// Formats a numeric value as Indian-locale currency (₹).
  String _formatCurrency(dynamic value) {
    if (value == null) return '₹0.00';
    final num = double.tryParse(value.toString()) ?? 0.0;
    final formatter = NumberFormat('#,##,##0.00', 'en_IN');
    return '₹${formatter.format(num)}';
  }

  double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final invoiceNumber = widget.data['invoice_number']?.toString() ?? 'N/A';
    final invoiceDate = _formatDate(widget.data['invoice_date']);
    final saleType = widget.data['sale_type']?.toString() ?? 'Credit';
    final rawClient = (widget.data['client_id_raw'] ?? widget.data['client_id'])
        ?.toString();
    // A Cash sale with no client is a Cash Ledger bill.
    final isCashLedger =
        (rawClient == null || rawClient.isEmpty) && saleType == 'Cash';
    final clientName = isCashLedger
        ? CashLedger.name
        : _clientName ?? widget.data['client_id']?.toString() ?? 'N/A';

    final items = _parseItems();
    final oldItems = _parseOldItems();

    final hasTds =
        widget.data['tds_percentage'] != null &&
        widget.data['tds_percentage'].toString().isNotEmpty &&
        widget.data['tds_percentage'].toString() != 'null';
    final tdsPercentage = _toDouble(widget.data['tds_percentage']);
    final grandTotal = _toDouble(widget.data['grand_total']);

    // Compute subtotal + discount from items
    double subTotal = 0;
    double totalDiscount = 0;
    for (final item in items) {
      final qty = _toDouble(item['qty'] ?? 1);
      final rate = _toDouble(item['rate'] ?? 0);
      final lineTotal = _toDouble(item['total'] ?? qty * rate);
      subTotal += qty * rate;
      totalDiscount += (qty * rate) - lineTotal;
    }
    final afterDiscount = subTotal - totalDiscount;
    final tdsAmount = hasTds ? afterDiscount * tdsPercentage / 100 : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // ── Header ──────────────────────────────────────────────────────────
        _buildHeader(
          context,
          theme,
          colorScheme,
          invoiceNumber: invoiceNumber,
          invoiceDate: invoiceDate,
          clientName: clientName,
          saleType: saleType,
        ),
        const SizedBox(height: 16),

        // ── Reference details (file number, loan account, ...) ─────────────
        if (_hasReferenceDetails) ...[
          _buildReferenceCard(context, theme, colorScheme),
          const SizedBox(height: 16),
        ],

        // ── Items Table ──────────────────────────────────────────────────────
        _buildItemsCard(
          context,
          theme,
          colorScheme,
          items: items,
          oldItems: oldItems,
        ),
        const SizedBox(height: 16),

        // ── Financial Summary ────────────────────────────────────────────────
        _buildSummaryCard(
          context,
          theme,
          colorScheme,
          subTotal: subTotal,
          totalDiscount: totalDiscount,
          afterDiscount: afterDiscount,
          hasTds: hasTds,
          tdsPercentage: tdsPercentage,
          tdsAmount: tdsAmount,
          grandTotal: grandTotal,
        ),
      ],
    );
  }

  // ── Header card ────────────────────────────────────────────────────────────

  Widget _buildHeader(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme, {
    required String invoiceNumber,
    required String invoiceDate,
    required String clientName,
    required String saleType,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Invoice number + date badges
          Row(
            children: [
              // Invoice number badge
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.indigo.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.indigo.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.receipt_long_rounded,
                      size: 14,
                      color: Colors.indigo.shade600,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      invoiceNumber,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: Colors.indigo.shade700,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // Sale Type badge
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: saleType == 'Cash'
                      ? Colors.teal.withValues(alpha: 0.1)
                      : Colors.deepOrange.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: saleType == 'Cash'
                        ? Colors.teal.withValues(alpha: 0.3)
                        : Colors.deepOrange.withValues(alpha: 0.3),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      saleType == 'Cash'
                          ? Icons.money_rounded
                          : Icons.credit_card_rounded,
                      size: 14,
                      color: saleType == 'Cash'
                          ? Colors.teal.shade700
                          : Colors.deepOrange.shade700,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      saleType,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: saleType == 'Cash'
                            ? Colors.teal.shade800
                            : Colors.deepOrange.shade800,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (_isFieldChanged('sale_type')) ...[
                const SizedBox(width: 6),
                _changedDot(colorScheme),
              ],

              if (_isFieldChanged('invoice_date')) ...[
                const SizedBox(width: 8),
                _changedDot(colorScheme),
              ],
              const Spacer(),

              // Date badge
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.5,
                  ),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: colorScheme.outline.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.calendar_today_rounded,
                      size: 13,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      invoiceDate,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Client name
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.person_rounded,
                size: 18,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Client',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.4,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            clientName,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.onSurface,
                            ),
                          ),
                        ),
                        if (_isFieldChanged('client_id'))
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: _changedDot(colorScheme),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Items table card ────────────────────────────────────────────────────────

  Widget _buildItemsCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme, {
    required List<Map<String, dynamic>> items,
    required List<Map<String, dynamic>> oldItems,
  }) {
    if (items.isEmpty) {
      return _sectionCard(
        context,
        theme,
        colorScheme,
        title: 'Invoice Items',
        icon: Icons.list_alt_rounded,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'No items',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    }

    // Check if items have changed at all (compare JSON strings)
    final bool itemsChanged = _isFieldChanged('items');

    return _sectionCard(
      context,
      theme,
      colorScheme,
      title: 'Invoice Items',
      icon: Icons.list_alt_rounded,
      changedIndicator: itemsChanged,
      child: Column(
        children: [
          // Table header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colorScheme.primary.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: Text(
                    'Item / Service',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                _headerCell(theme, colorScheme, 'Qty', flex: 1),
                _headerCell(theme, colorScheme, 'Rate', flex: 2),
                _headerCell(theme, colorScheme, 'Disc %', flex: 1),
                _headerCell(
                  theme,
                  colorScheme,
                  'Total',
                  flex: 2,
                  align: TextAlign.right,
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),

          // Rows
          ...items.asMap().entries.map((entry) {
            final i = entry.key;
            final item = entry.value;

            final qty = _toDouble(item['qty'] ?? 1);
            final rate = _toDouble(item['rate'] ?? 0);
            final lineTotal = _toDouble(item['total'] ?? qty * rate);
            final discountPct = (qty * rate > 0)
                ? ((1 - lineTotal / (qty * rate)) * 100)
                : 0.0;

            // Detect row-level change vs old items
            bool rowChanged = false;
            if (itemsChanged && i < oldItems.length) {
              final oldItem = oldItems[i];
              rowChanged =
                  item['id'] != oldItem['id'] ||
                  item['name'] != oldItem['name'] ||
                  item['qty'].toString() != oldItem['qty'].toString() ||
                  item['rate'].toString() != oldItem['rate'].toString() ||
                  item['total'].toString() != oldItem['total'].toString();
            } else if (itemsChanged && i >= oldItems.length) {
              rowChanged = true; // new row
            }

            final isEven = i % 2 == 0;
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: rowChanged
                    ? colorScheme.primaryContainer.withValues(alpha: 0.18)
                    : isEven
                    ? colorScheme.surfaceContainerLowest
                    : colorScheme.surface,
                borderRadius: BorderRadius.circular(6),
                border: rowChanged
                    ? Border.all(
                        color: colorScheme.primary.withValues(alpha: 0.25),
                      )
                    : null,
              ),
              child: Row(
                children: [
                  // Name
                  Expanded(
                    flex: 4,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (rowChanged)
                          Padding(
                            padding: const EdgeInsets.only(right: 6, top: 2),
                            child: _changedDot(colorScheme),
                          ),
                        Expanded(
                          child: Text(
                            _serviceNames[item['id']?.toString()] ??
                                item['name']?.toString() ??
                                'Unnamed item',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: rowChanged
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Qty
                  Expanded(
                    flex: 1,
                    child: Text(
                      _formatNum(qty),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  // Rate
                  Expanded(
                    flex: 2,
                    child: Text(
                      _formatCurrency(rate),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  // Discount
                  Expanded(
                    flex: 1,
                    child: Text(
                      discountPct > 0.01
                          ? '${discountPct.toStringAsFixed(1)}%'
                          : '0',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: discountPct > 0.01
                            ? Colors.orange.shade700
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  // Line total
                  Expanded(
                    flex: 2,
                    child: Text(
                      _formatCurrency(lineTotal),
                      textAlign: TextAlign.right,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _headerCell(
    ThemeData theme,
    ColorScheme colorScheme,
    String label, {
    int flex = 1,
    TextAlign align = TextAlign.start,
  }) {
    return Expanded(
      flex: flex,
      child: Text(
        label,
        textAlign: align,
        style: theme.textTheme.labelMedium?.copyWith(
          color: colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  // ── Financial summary card ─────────────────────────────────────────────────

  Widget _buildSummaryCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme, {
    required double subTotal,
    required double totalDiscount,
    required double afterDiscount,
    required bool hasTds,
    required double tdsPercentage,
    required double tdsAmount,
    required double grandTotal,
  }) {
    final grandTotalChanged = _isFieldChanged('grand_total');
    final tdsChanged = _isFieldChanged('tds_percentage');

    return _sectionCard(
      context,
      theme,
      colorScheme,
      title: 'Summary',
      icon: Icons.summarize_rounded,
      child: Column(
        children: [
          _summaryRow(
            theme,
            colorScheme,
            'Sub Total',
            _formatCurrency(subTotal),
          ),
          if (totalDiscount > 0.005)
            _summaryRow(
              theme,
              colorScheme,
              'Total Discount',
              '- ${_formatCurrency(totalDiscount)}',
              valueColor: Colors.orange.shade700,
            ),
          if (totalDiscount > 0.005)
            _summaryRow(
              theme,
              colorScheme,
              'After Discount',
              _formatCurrency(afterDiscount),
            ),
          if (hasTds)
            _summaryRow(
              theme,
              colorScheme,
              'TDS (${_formatNum(tdsPercentage)}%)',
              '- ${_formatCurrency(tdsAmount)}',
              valueColor: Colors.red.shade700,
              isChanged: tdsChanged,
            ),
          const SizedBox(height: 4),
          Divider(color: colorScheme.outline.withValues(alpha: 0.5)),
          const SizedBox(height: 4),

          // Grand Total — prominent row
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: grandTotalChanged
                  ? colorScheme.primaryContainer.withValues(alpha: 0.25)
                  : colorScheme.primary.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(10),
              border: grandTotalChanged
                  ? Border.all(
                      color: colorScheme.primary.withValues(alpha: 0.4),
                    )
                  : Border.all(
                      color: colorScheme.primary.withValues(alpha: 0.15),
                    ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Text(
                      'Grand Total',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.primary,
                      ),
                    ),
                    if (grandTotalChanged) ...[
                      const SizedBox(width: 6),
                      _changedDot(colorScheme),
                    ],
                  ],
                ),
                Text(
                  _formatCurrency(grandTotal),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryRow(
    ThemeData theme,
    ColorScheme colorScheme,
    String label,
    String value, {
    Color? valueColor,
    bool isChanged = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (isChanged) ...[
                const SizedBox(width: 6),
                _changedDot(colorScheme),
              ],
            ],
          ),
          Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: isChanged ? FontWeight.bold : FontWeight.w500,
              color:
                  valueColor ?? colorScheme.onSurface.withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
    );
  }

  // ── Reference details card ─────────────────────────────────────────────────

  String _refValue(Map<String, dynamic>? source, InvoiceReferenceField f) =>
      _textOf(source, f.key);

  String _textOf(Map<String, dynamic>? source, String key) {
    final v = source?[key];
    if (v == null) return '';
    final text = v.toString().trim();
    return text == 'null' ? '' : text;
  }

  bool _refChanged(InvoiceReferenceField f) =>
      widget.oldData != null &&
      _refValue(widget.data, f) != _refValue(widget.oldData, f);

  /// Shown when the request (or, for an update, the old row) has any value.
  bool get _hasReferenceDetails =>
      InvoiceReferenceField.values.any(
        (f) =>
            _refValue(widget.data, f).isNotEmpty ||
            _refValue(widget.oldData, f).isNotEmpty,
      ) ||
      _textOf(widget.data, kInvoiceSubjectKey).isNotEmpty ||
      _textOf(widget.oldData, kInvoiceSubjectKey).isNotEmpty;

  bool get _subjectChanged =>
      widget.oldData != null &&
      _textOf(widget.data, kInvoiceSubjectKey) !=
          _textOf(widget.oldData, kInvoiceSubjectKey);

  Widget _buildReferenceCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return _sectionCard(
      context,
      theme,
      colorScheme,
      title: 'Reference Details',
      icon: Icons.badge_outlined,
      changedIndicator:
          InvoiceReferenceField.values.any(_refChanged) || _subjectChanged,
      child: Column(
        children: [
          for (final f in InvoiceReferenceField.values)
            _summaryRow(
              theme,
              colorScheme,
              f.label,
              _refValue(widget.data, f).isEmpty
                  ? '—'
                  : _refValue(widget.data, f),
              isChanged: _refChanged(f),
            ),
          _summaryRow(
            theme,
            colorScheme,
            'Subject',
            _textOf(widget.data, kInvoiceSubjectKey).isEmpty
                ? '—'
                : _textOf(widget.data, kInvoiceSubjectKey),
            isChanged: _subjectChanged,
          ),
        ],
      ),
    );
  }

  // ── Shared section card wrapper ────────────────────────────────────────────

  Widget _sectionCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme, {
    required String title,
    required IconData icon,
    required Widget child,
    bool changedIndicator = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: changedIndicator
              ? colorScheme.primary.withValues(alpha: 0.3)
              : colorScheme.outline.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Card header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.primary.withValues(alpha: 0.06),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(11),
                topRight: Radius.circular(11),
              ),
            ),
            child: Row(
              children: [
                Icon(icon, size: 18, color: colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (changedIndicator) ...[
                  const SizedBox(width: 8),
                  _changedDot(colorScheme),
                ],
              ],
            ),
          ),

          // Card body
          Padding(padding: const EdgeInsets.all(16), child: child),
        ],
      ),
    );
  }

  // ── Micro-helpers ──────────────────────────────────────────────────────────

  Widget _changedDot(ColorScheme colorScheme) =>
      Icon(Icons.circle, size: 7, color: colorScheme.primary);

  String _formatNum(double v) {
    if (v == v.toInt()) return v.toInt().toString();
    return v
        .toStringAsFixed(2)
        .replaceAll(RegExp(r'0+$'), '')
        .replaceAll(RegExp(r'\.$'), '');
  }
}
