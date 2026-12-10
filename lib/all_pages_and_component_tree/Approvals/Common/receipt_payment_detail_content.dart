import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import '../../../../database/database.dart';

/// Builds a rich, card-based receipt payment detail UI for approvals.
/// Shows a client header (name, address, state, tag) followed by
/// receipt payment details and per-invoice allocations.
class ReceiptPaymentDetailContent extends StatelessWidget {
  final Map<String, dynamic> data;
  final Map<String, dynamic>? oldData;

  const ReceiptPaymentDetailContent({
    super.key,
    required this.data,
    this.oldData,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currency = NumberFormat('#,##,###.##');

    // ── Extract receipt payment fields ──────────────────────────
    final paymentDate = data['payment_date'] != null
        ? DateTime.tryParse(data['payment_date'])
        : null;
    final transactionType = data['transaction_type']?.toString();
    final summary = data['summary']?.toString();
    final paymentAmount = (data['payment_amount'] as num?)?.toDouble() ?? 0.0;
    final paymentNumber = data['payment_number']?.toString();
    // Use the raw UUID for DB lookups (client_id is resolved to name by UuidResolver)
    final clientId =
        data['client_id_raw']?.toString() ?? data['client_id']?.toString();
    // Resolved client name from UuidResolver (for display if DB fetch fails)
    final resolvedClientName = data['client_id']?.toString();

    // Parse per-invoice allocations
    List<Map<String, dynamic>> allocations = [];
    if (data['per_invoice_payment'] != null &&
        data['per_invoice_payment'].toString().isNotEmpty) {
      try {
        final list =
            jsonDecode(data['per_invoice_payment'].toString()) as List<dynamic>;
        allocations = list.cast<Map<String, dynamic>>();
      } catch (_) {}
    }

    // Helper to check if a field has changed
    bool isFieldChanged(String key) {
      if (oldData == null) return false;
      final newValue = data[key]?.toString();
      final oldValue = oldData![key]?.toString();
      return newValue != oldValue;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // ── Client Header (fetched from DB) ─────────────────────
        if (clientId != null)
          _buildClientHeader(
            context,
            theme,
            colorScheme,
            clientId,
            resolvedClientName,
          ),
        const SizedBox(height: 16),

        // ── Payment Details Card ────────────────────────────────
        _buildCard(
          context,
          theme,
          colorScheme,
          title: 'Payment Details',
          icon: Icons.receipt_long_outlined,
          children: [
            if (paymentDate != null)
              _buildDetailRow(
                context,
                theme,
                colorScheme,
                Icons.calendar_today_outlined,
                'Payment Date',
                DateFormat('dd MMM yyyy').format(paymentDate),
                isChanged: isFieldChanged('payment_date'),
              ),
            if (paymentNumber != null && paymentNumber.isNotEmpty)
              _buildDetailRow(
                context,
                theme,
                colorScheme,
                Icons.tag_outlined,
                'Payment Number',
                paymentNumber,
                isChanged: isFieldChanged('payment_number'),
              ),
            if (transactionType != null && transactionType.isNotEmpty)
              _buildDetailRow(
                context,
                theme,
                colorScheme,
                Icons.swap_horiz_outlined,
                'Transaction Type',
                transactionType,
                isChanged: isFieldChanged('transaction_type'),
              ),
            if (summary != null && summary.isNotEmpty)
              _buildDetailRow(
                context,
                theme,
                colorScheme,
                Icons.notes_outlined,
                'Summary',
                summary,
                isChanged: isFieldChanged('summary'),
              ),
            _buildDetailRow(
              context,
              theme,
              colorScheme,
              Icons.currency_rupee_outlined,
              'Payment Amount',
              '₹${currency.format(paymentAmount)}',
              isChanged: isFieldChanged('payment_amount'),
              valueColor: Colors.green,
              bold: true,
            ),
          ],
        ),

        // ── Adjusted Invoices Card ──────────────────────────────
        if (allocations.isNotEmpty) ...[
          const SizedBox(height: 16),
          _buildCard(
            context,
            theme,
            colorScheme,
            title: 'Adjusted Invoices',
            icon: Icons.list_alt_outlined,
            children: [
              for (int i = 0; i < allocations.length; i++) ...[
                _buildAllocationRow(
                  context,
                  theme,
                  colorScheme,
                  allocations[i],
                  currency,
                ),
                if (i < allocations.length - 1)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Divider(
                      color: colorScheme.outline.withValues(alpha: 0.3),
                      height: 1,
                    ),
                  ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  /// Builds the client header by looking up client details from the database.
  Widget _buildClientHeader(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    String clientId,
    String? resolvedClientName,
  ) {
    return FutureBuilder<Client?>(
      future: _fetchClient(clientId),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: colorScheme.outline.withValues(alpha: 0.8),
              ),
            ),
            child: const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          );
        }

        if (snapshot.hasError || snapshot.data == null) {
          return Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: colorScheme.outline.withValues(alpha: 0.8),
              ),
            ),
            child: Text(
              resolvedClientName ?? 'Client ID: $clientId',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
            ),
          );
        }

        final client = snapshot.data!;
        final name = client.name ?? 'Unknown';
        final isOrg = client.org;
        final isReferred = client.clientSource == 'Referred';
        final address =
            (isReferred &&
                client.refFirmAddress != null &&
                client.refFirmAddress!.isNotEmpty)
            ? client.refFirmAddress!
            : (client.address ?? '');
        final state = client.state ?? '';
        final email = client.email ?? '';

        return Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: colorScheme.primaryContainer.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.8),
            ),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: colorScheme.primary.withValues(alpha: 0.1),
                child: Icon(
                  isOrg ? Icons.business_rounded : Icons.person_rounded,
                  color: colorScheme.primary,
                  size: 28,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Name (show ref firm name if referred)
                    if (isReferred &&
                        client.refFirmName != null &&
                        client.refFirmName!.isNotEmpty) ...[
                      Text(
                        client.refFirmName!,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Text(
                            'Client Name: ',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Flexible(
                            child: Text(
                              name,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ] else ...[
                      Text(
                        name,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                    // Email
                    if (email.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        email,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    // Address
                    if (address.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Address: ',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              address,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                    // State
                    if (state.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        state,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // Tag
              _buildClientTag(theme, isOrg: isOrg, isReferred: isReferred),
            ],
          ),
        );
      },
    );
  }

  /// Builds the client type tag (Organization / Referred / Individual).
  Widget _buildClientTag(
    ThemeData theme, {
    required bool isOrg,
    required bool isReferred,
  }) {
    Color bgColor;
    Color borderColor;
    Color textColor;
    String label;

    if (isReferred) {
      bgColor = Colors.orange.withValues(alpha: 0.1);
      borderColor = Colors.orange.withValues(alpha: 0.3);
      textColor = Colors.orange.shade700;
      label = 'REFERRED';
    } else if (isOrg) {
      bgColor = Colors.blue.withValues(alpha: 0.1);
      borderColor = Colors.blue.withValues(alpha: 0.3);
      textColor = Colors.blue;
      label = 'ORGANIZATION';
    } else {
      bgColor = Colors.green.withValues(alpha: 0.1);
      borderColor = Colors.green.withValues(alpha: 0.3);
      textColor = Colors.green;
      label = 'INDIVIDUAL';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderColor),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: textColor,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  /// Fetches a client from the local database by ID.
  Future<Client?> _fetchClient(String clientId) async {
    final db = AppDatabase.instance;
    return (db.select(db.clients)
          ..where((t) => t.id.equals(clientId))
          ..where((t) => t.rowDeleted.equals(false)))
        .getSingleOrNull();
  }

  Widget _buildCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme, {
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.4)),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(12),
                topRight: Radius.circular(12),
              ),
              border: Border(
                bottom: BorderSide(
                  color: colorScheme.outline.withValues(alpha: 0.2),
                ),
              ),
            ),
            child: Row(
              children: [
                Icon(icon, size: 20, color: colorScheme.primary),
                const SizedBox(width: 12),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    IconData icon,
    String label,
    String value, {
    bool isChanged = false,
    Color? valueColor,
    bool bold = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: isChanged ? const EdgeInsets.all(8) : null,
        decoration: isChanged
            ? BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: colorScheme.primary.withValues(alpha: 0.3),
                ),
              )
            : null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: 12),
            SizedBox(
              width: 140,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      '$label:',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (isChanged) ...[
                    const SizedBox(width: 4),
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Icon(
                        Icons.circle,
                        size: 6,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                value.isNotEmpty ? value : 'N/A',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color:
                      valueColor ??
                      colorScheme.onSurface.withValues(alpha: 0.7),
                  fontWeight: bold
                      ? FontWeight.bold
                      : (isChanged ? FontWeight.w600 : FontWeight.normal),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAllocationRow(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    Map<String, dynamic> allocation,
    NumberFormat currency,
  ) {
    final invoiceId = allocation['invoice_id']?.toString();
    final amount = (allocation['amount'] as num?)?.toDouble() ?? 0.0;

    return FutureBuilder<Invoice?>(
      future: _fetchInvoice(invoiceId),
      builder: (context, snapshot) {
        final invoice = snapshot.data;
        final invoiceNumber = invoice?.invoiceNumber ?? 'Unknown';
        final invoiceDate = invoice?.invoiceDate;
        final dateStr = invoiceDate != null
            ? DateFormat('dd MMM yyyy').format(invoiceDate)
            : 'N/A';
        final billed = invoice?.grandTotal ?? 0.0;

        return Row(
          children: [
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    invoiceNumber,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    dateStr,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'Billed: ₹${currency.format(billed)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Adjusted: ₹${currency.format(amount)}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: Colors.green,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Future<Invoice?> _fetchInvoice(String? invoiceId) async {
    if (invoiceId == null || invoiceId.isEmpty) return null;
    final db = AppDatabase.instance;
    return (db.select(
      db.invoices,
    )..where((t) => t.id.equals(invoiceId))).getSingleOrNull();
  }
}
