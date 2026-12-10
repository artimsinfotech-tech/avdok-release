import 'package:avdok/Global/functions/financial_year.dart';
import 'dart:async';
import 'dart:convert';
import 'package:drift/drift.dart' hide Column;
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../../Global/Components/confirmation_dialog.dart';
import '../../../../Global/functions/notification_recipients.dart';
import '../../../../Global/functions/user_permission.dart';
import '../../../../Global/toast/toast_service.dart';
import '../../../../Global/widgets/custom_dropdown.dart';
import '../../../../database/database.dart';
import '../../../../database/local_to_cloud.dart';
import '../../../../services/approval_service.dart';
import '../../../../services/globals.dart';
import '../../../../Global/Components/section_card.dart';
import 'add_or_edit_invoice_payment.dart';

class ClientLedger extends StatefulWidget {
  final Client client;

  const ClientLedger({super.key, required this.client});

  @override
  State<ClientLedger> createState() => _ClientLedgerState();
}

class _ClientLedgerState extends State<ClientLedger> {
  /// The currently-selected financial year in short form, e.g.
  /// `"23-24"`. Defaults to the financial year that contains
  /// today's date (organization FY order) on first build.
  String? _selectedFy = _currentFinancialYear();

  // Permission state
  bool _isAdmin = false;
  bool _canCreate = false;
  bool _canUpdate = false;
  bool _canDelete = false;

  // Pending approval tracking
  List<String> _pendingApprovalIds = [];
  StreamSubscription<List<String>>? _pendingApprovalsSub;
  StreamSubscription<Permission>? _permissionSub;

  /// Returns the organization's financial year that contains [now] in the
  /// short form `"YY-YY"` (`"YY"` for a January start). Used to default the
  /// dropdown selection to whichever FY "now" belongs to.
  static String _currentFinancialYear([DateTime? now]) {
    final fy = FinancialYear.current;
    return fy.shortLabel(fy.startYearOf(now ?? DateTime.now()));
  }

  Stream<List<Invoice>> _watchInvoicesForClient(String clientId) {
    final db = AppDatabase.instance;
    return (db.select(db.invoices)
          ..where((t) => t.clientId.equals(clientId))
          ..where((t) => t.rowDeleted.equals(false))
          ..orderBy([
            (t) => OrderingTerm.desc(t.invoiceDate),
            (t) => OrderingTerm.desc(t.createdAt),
          ]))
        .watch();
  }

  Stream<List<ReceiptPaymentData>> _watchPaymentsForClient(String clientId) {
    final db = AppDatabase.instance;
    return (db.select(db.receiptPayment)
          ..where((t) => t.clientId.equals(clientId))
          ..where((t) => t.rowDeleted.equals(false))
          ..orderBy([
            (t) => OrderingTerm.desc(t.paymentDate),
          ]))
        .watch();
  }

  /// Returns the organization's financial year for [date] in the short
  /// form `"YY-YY"` (e.g. with an April start 15/02/2024 → `"23-24"`).
  String _financialYearOf(DateTime date) {
    final fy = FinancialYear.current;
    return fy.shortLabel(fy.startYearOf(date));
  }

  /// Builds the sorted-descending list of financial years to show
  /// in the dropdown. The current (today's) FY is always included
  /// so the dropdown has a valid initial selection even when the
  /// client has no payments in that FY yet. Any other FYs come from
  /// the payments' `paymentDate` field (payments without a date are
  /// ignored). Years are sorted newest-first.
  List<String> _availableFinancialYears(List<ReceiptPaymentData> payments) {
    final years = <String>{_currentFinancialYear()};
    for (final p in payments) {
      final d = p.paymentDate;
      if (d == null) continue;
      years.add(_financialYearOf(d));
    }
    final list = years.toList()..sort((a, b) => b.compareTo(a)); // newest first
    return list;
  }

  @override
  void initState() {
    super.initState();
    _initPermissions();
    _initPendingApprovals();
  }

  @override
  void dispose() {
    _pendingApprovalsSub?.cancel();
    _permissionSub?.cancel();
    super.dispose();
  }

  void _initPermissions() {
    final user = Globals.userDetails;
    if (user == null) return;

    _isAdmin = user.admin == true ||
        user.adminAdvocate == true ||
        user.designationId == null;

    if (_isAdmin) {
      setState(() {
        _canCreate = true;
        _canUpdate = true;
        _canDelete = true;
      });
      return;
    }

    _permissionSub =
        watchUserPermission('accounts_receipts').listen((permission) {
      if (!mounted) return;
      setState(() {
        _canCreate = permission.hasCanCreate;
        _canUpdate = permission.hasCanUpdate;
        _canDelete = permission.hasCanDelete;
      });
    });
  }

  void _initPendingApprovals() {
    _pendingApprovalsSub = ApprovalService.watchPendingApprovalIds(
      'receipt_payment',
    ).listen((ids) {
      if (!mounted) return;
      setState(() {
        _pendingApprovalIds = ids;
      });
    });
  }

  bool _isPendingApproval(String paymentId) {
    return _pendingApprovalIds.contains(paymentId);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return StreamBuilder<List<Invoice>>(
      stream: _watchInvoicesForClient(widget.client.id),
      builder: (context, invoiceSnapshot) {

        final invoices = invoiceSnapshot.data ?? [];

        // Total sale from invoices (overall, unfiltered)
        double totalBilled = 0.0;
        for (final invoice in invoices) {
          totalBilled += invoice.grandTotal ?? 0.0;
        }

        return StreamBuilder<List<ReceiptPaymentData>>(
          stream: _watchPaymentsForClient(widget.client.id),
          builder: (context, paymentSnapshot) {

            final payments = paymentSnapshot.data ?? [];

            // Paid amount = sum of receipt_payment.payment_amount
            double totalPaid = 0.0;
            for (final payment in payments) {
              totalPaid += payment.paymentAmount ?? 0.0;
            }

            // Build invoice lookup map for adjusted invoice numbers
            final invoiceMap = <String, Invoice>{
              for (final inv in invoices) inv.id: inv,
            };

            // Compute available FYs from payment dates
            final availableFys = _availableFinancialYears(payments);
            if (_selectedFy != null &&
                !availableFys.contains(_selectedFy)) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  setState(() {
                    final currentFy = _currentFinancialYear();
                    _selectedFy = availableFys.contains(currentFy)
                        ? currentFy
                        : (availableFys.isEmpty
                            ? null
                            : availableFys.first);
                  });
                }
              });
            }

            // Filter payments by selected FY
            final filteredPayments = (_selectedFy == null
                    ? payments
                    : payments
                        .where(
                          (p) =>
                              p.paymentDate != null &&
                              _financialYearOf(p.paymentDate!) ==
                                  _selectedFy,
                        )
                        .toList())
                  ..sort((a, b) {
                    final aDate = a.paymentDate ??
                        DateTime.fromMillisecondsSinceEpoch(0);
                    final bDate = b.paymentDate ??
                        DateTime.fromMillisecondsSinceEpoch(0);
                    return bDate.compareTo(aDate); // newest first
                  });

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Client Brief Header
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer
                        .withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color:
                          colorScheme.outline.withValues(alpha: 0.8),
                    ),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 28,
                        backgroundColor: colorScheme.primary
                            .withValues(alpha: 0.1),
                        child: Icon(
                          widget.client.org
                              ? Icons.business_rounded
                              : Icons.person_rounded,
                          color: colorScheme.primary,
                          size: 28,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment:
                              CrossAxisAlignment.start,
                          children: [
                            if (widget.client.clientSource ==
                                    'Referred' &&
                                widget.client.refFirmName !=
                                    null &&
                                widget.client.refFirmName!
                                    .isNotEmpty) ...[
                              Text(
                                widget.client.refFirmName!,
                                style: theme.textTheme.titleMedium
                                    ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Text(
                                    'Client Name: ',
                                    style: theme
                                        .textTheme.bodySmall
                                        ?.copyWith(
                                      color: colorScheme
                                          .onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Flexible(
                                    child: Text(
                                      widget.client.name ??
                                          'Unknown',
                                      style: theme
                                          .textTheme.bodySmall
                                          ?.copyWith(
                                        color: colorScheme
                                            .onSurfaceVariant,
                                      ),
                                      overflow:
                                          TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ] else ...[
                              Text(
                                widget.client.name ?? 'Unknown',
                                style: theme.textTheme.titleMedium
                                    ?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                            if (widget.client.email != null &&
                                widget.client.email!
                                    .isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                widget.client.email!,
                                style: theme.textTheme.bodySmall
                                    ?.copyWith(
                                  color:
                                      colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                            if (((widget.client.clientSource ==
                                            'C' &&
                                        widget.client
                                                .refFirmAddress !=
                                            null &&
                                        widget
                                            .client
                                            .refFirmAddress!
                                            .isNotEmpty)
                                    ? widget.client.refFirmAddress!
                                    : (widget.client.address ??
                                        ''))
                                .isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Row(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Address: ',
                                    style: theme
                                        .textTheme.bodySmall
                                        ?.copyWith(
                                      color: colorScheme
                                          .onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      (widget.client
                                                      .clientSource ==
                                                  'Referred' &&
                                              widget.client
                                                      .refFirmAddress !=
                                                  null &&
                                              widget
                                                  .client
                                                  .refFirmAddress!
                                                  .isNotEmpty)
                                          ? widget.client
                                              .refFirmAddress!
                                          : (widget.client
                                                  .address ??
                                              ''),
                                      style: theme
                                          .textTheme.bodySmall
                                          ?.copyWith(
                                        color: colorScheme
                                            .onSurfaceVariant,
                                      ),
                                      maxLines: 2,
                                      overflow:
                                          TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            if (widget.client.state != null &&
                                widget.client.state!
                                    .isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                widget.client.state!,
                                style: theme.textTheme.bodySmall
                                    ?.copyWith(
                                  color:
                                      colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (widget.client.clientSource !=
                              'Referred')
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: widget.client.org
                                    ? Colors.blue
                                        .withValues(alpha: 0.1)
                                    : Colors.green
                                        .withValues(alpha: 0.1),
                                borderRadius:
                                    BorderRadius.circular(8),
                                border: Border.all(
                                  color: widget.client.org
                                      ? Colors.blue
                                          .withValues(alpha: 0.3)
                                      : Colors.green
                                          .withValues(alpha: 0.3),
                                ),
                              ),
                              child: Text(
                                widget.client.org
                                    ? 'ORGANIZATION'
                                    : 'INDIVIDUAL',
                                style: theme.textTheme.labelSmall
                                    ?.copyWith(
                                  color: widget.client.org
                                      ? Colors.blue
                                      : Colors.green,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          if (widget.client.clientSource ==
                              'Referred') ...[
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.orange
                                    .withValues(alpha: 0.1),
                                borderRadius:
                                    BorderRadius.circular(8),
                                border: Border.all(
                                  color: Colors.orange
                                      .withValues(alpha: 0.3),
                                ),
                              ),
                              child: Text(
                                'REFERRED',
                                style: theme.textTheme.labelSmall
                                    ?.copyWith(
                                  color: Colors.orange.shade700,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // Financial Summary Metrics
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isNarrow = constraints.maxWidth < 500;
                    final metricCards = [
                      _buildMetricCard(
                        title: 'Total Sale',
                        amount: totalBilled,
                        color: Colors.blue,
                        icon: Icons.account_balance_wallet_outlined,
                        colorScheme: colorScheme,
                        textTheme: textTheme,
                      ),
                      _buildMetricCard(
                        title: 'Paid Amount',
                        amount: totalPaid,
                        color: Colors.green,
                        icon: Icons.check_circle_outline_rounded,
                        colorScheme: colorScheme,
                        textTheme: textTheme,
                      ),
                      _buildMetricCard(
                        title: 'Balance',
                        amount: totalBilled - totalPaid,
                        color: Colors.orange,
                        icon: Icons.pending_actions_outlined,
                        colorScheme: colorScheme,
                        textTheme: textTheme,
                      ),
                    ];

                    if (isNarrow) {
                      return Column(
                        children: [
                          for (int i = 0; i < metricCards.length; i++) ...[
                            if (i > 0) const SizedBox(height: 12),
                            metricCards[i],
                          ],
                        ],
                      );
                    }

                    return Row(
                      children: [
                        for (int i = 0; i < metricCards.length; i++) ...[
                          if (i > 0) const SizedBox(width: 16),
                          Expanded(child: metricCards[i]),
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 24),

                // Recived Payments List
                SectionCard(
                  title: 'Recived Payments',
                  icon: Icons.payments_outlined,
                  headerActions: [
                    if (availableFys.isNotEmpty)
                      _buildFyDropdown(
                        availableFys: availableFys,
                        colorScheme: colorScheme,
                      ),
                    if (availableFys.isNotEmpty && _canCreate)
                      const SizedBox(width: 8),
                    if (_canCreate)
                      _buildAddPaymentButton(
                          colorScheme: colorScheme),
                  ],
                  children: [
                    if (filteredPayments.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            vertical: 24),
                        child: Center(
                          child: Column(
                            children: [
                              Icon(
                                Icons.payments_outlined,
                                size: 40,
                                color: colorScheme.primary
                                    .withValues(alpha: 0.3),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                payments.isEmpty
                                    ? 'No payment records found for this client.'
                                    : 'No payments in the selected financial year.',
                                style: theme
                                    .textTheme.bodyMedium
                                    ?.copyWith(
                                  color: colorScheme.primary
                                      .withValues(alpha: 0.5),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      ...List.generate(
                          filteredPayments.length, (index) {
                        final payment = filteredPayments[index];
                        return _buildPaymentRow(
                          payment: payment,
                          invoiceMap: invoiceMap,
                          colorScheme: colorScheme,
                          textTheme: textTheme,
                          isFirst: index == 0,
                          isLast: index ==
                              filteredPayments.length - 1,
                        );
                      }),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Builds the financial-year dropdown that filters the ledger
  /// list. Items are the FYs derived from the bills' dates,
  /// newest-first. The initial selection is the FY that contains
  /// today's date.
  Widget _buildFyDropdown({
    required List<String> availableFys,
    required ColorScheme colorScheme,
  }) {
    final items = <DropdownMenuItem<String?>>[
      ...availableFys.map(
        (fy) => DropdownMenuItem<String?>(value: fy, child: Text('FY $fy')),
      ),
    ];

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 125),
      child: CustomDropdown<String?>(
        value: _selectedFy,
        items: items,
        onChanged: (val) {
          if (val == null) return;
          setState(() {
            _selectedFy = val;
          });
        },
        hintText: 'Financial Year',
        validate: false,
        isRequired: false,
        menuMaxHeight: 280,
      ),
    );
  }

  /// Builds the "Add Payment" action button shown on the right of
  /// the Ledger List header. Tapping it currently surfaces a stub
  /// toast — wire this up to the real Add-Payment flow once the
  /// dialog widget is available.
  /// Opens the Add Invoice Payment as a bottom sheet (phone).
  void _showAddPaymentBottomSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: true,
      enableDrag: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => AddOrEditInvoicePayment(
        client: widget.client,
        onSaved: () {
          setState(() {});
        },
      ),
    );
  }

  /// Opens the Add Invoice Payment side-drawer, mirroring the
  /// same slide-from-right pattern used by the District drawer.
  void _showAddPaymentDrawer() {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: AddOrEditInvoicePayment(
                client: widget.client,
                onSaved: () {
                  setState(() {});
                },
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
              .animate(
                CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeInOutCubic,
                ),
              ),
          child: child,
        );
      },
    );
  }

  Widget _buildAddPaymentButton({required ColorScheme colorScheme}) {
    final isNarrow = MediaQuery.of(context).size.width < 600;

    if (isNarrow) {
      return IconButton(
        onPressed: () {
          if (!Globals.checkInternetWithToast()) return;
          _showAddPaymentBottomSheet();
        },
        icon: Icon(Icons.add, color: colorScheme.onPrimary),
        style: IconButton.styleFrom(
          backgroundColor: colorScheme.primary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        tooltip: 'Add Payment',
      );
    }

    return ElevatedButton.icon(
      onPressed: () {
        if (!Globals.checkInternetWithToast()) return;
        _showAddPaymentDrawer();
      },
      style: ElevatedButton.styleFrom(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        padding: const EdgeInsets.symmetric(
          horizontal: 24,
          vertical: 16,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      icon: const Icon(Icons.add, size: 20),
      label: const Text(
        'Add Payment',
        style: TextStyle(fontWeight: FontWeight.w600),
      ),
    );
  }

  void _showEditPaymentBottomSheet(ReceiptPaymentData payment) {
    if (!Globals.checkInternetWithToast()) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: true,
      enableDrag: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (context) => AddOrEditInvoicePayment(
        client: widget.client,
        existingPayment: payment,
        onSaved: () {
          setState(() {});
        },
      ),
    );
  }

  void _showEditPaymentDrawer(ReceiptPaymentData payment) {
    if (!Globals.checkInternetWithToast()) return;
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.black.withValues(alpha: 0.5),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: 500,
              height: double.infinity,
              child: AddOrEditInvoicePayment(
                client: widget.client,
                existingPayment: payment,
                onSaved: () {
                  setState(() {});
                },
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
              .animate(
                CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeInOutCubic,
                ),
              ),
          child: child,
        );
      },
    );
  }

  Future<void> _deletePayment(ReceiptPaymentData payment) async {
    if (!Globals.checkInternetWithToast()) return;

    final user = Globals.userDetails;
    if (user == null) return;

    final firmId = Globals.firmDetails?.id;
    if (firmId == null) return;

    final permission = await userPermission('accounts_receipts');
    if (!mounted) return;

    final isAdmin = user.admin == true ||
        user.adminAdvocate == true ||
        user.designationId == null;

    ConfirmationDialog.show(
      context: context,
      title: 'Delete Payment',
      message:
          'Are you sure you want to delete this payment? This will also revert the adjusted amounts from the linked invoices.',
      confirmText: 'Delete',
      isDestructive: true,
      icon: Icons.delete_outline_rounded,
      onConfirm: () async {
        try {
          // Parse per-invoice allocations to revert
          Map<String, double> allocations = {};
          if (payment.perInvoicePayment != null &&
              payment.perInvoicePayment!.isNotEmpty) {
            try {
              final decoded = jsonDecode(payment.perInvoicePayment!);
              if (decoded is Map) {
                allocations = decoded.map((key, value) =>
                    MapEntry(key, (value as num).toDouble()));
              } else if (decoded is List) {
                for (final item in decoded) {
                  if (item is Map) {
                    final invoiceId = item['invoice_id'] as String?;
                    final amount = (item['amount'] as num?)?.toDouble() ?? 0.0;
                    if (invoiceId != null) {
                      allocations[invoiceId] = amount;
                    }
                  }
                }
              }
            } catch (_) {}
          }

          if (isAdmin) {
            await _executeDirectDelete(payment, allocations, firmId);
          } else if (permission.hasCanDelete &&
              !permission.hasDeleteNeedsApproval) {
            await _executeDirectDelete(payment, allocations, firmId);
          } else if (permission.hasCanDelete &&
              permission.hasDeleteNeedsApproval) {
            await _sendDeleteApproval(payment, allocations, firmId, user);
          } else {
            if (mounted) {
              ToastService.show(
                'You do not have permission to delete receipt payments',
                type: ToastType.error,
              );
            }
          }
        } catch (e) {
          debugPrint('Error deleting receipt payment: $e');
          if (mounted) {
            ToastService.show(
              'Failed to delete payment: $e',
              type: ToastType.error,
            );
          }
        }
      },
    );
  }

  Future<void> _executeDirectDelete(
    ReceiptPaymentData payment,
    Map<String, double> allocations,
    String firmId,
  ) async {
    final db = AppDatabase.instance;

    await db.transaction(() async {
      // 1. Revert receipt amounts on linked invoices
      for (final entry in allocations.entries) {
        final invId = entry.key;
        final allocAmount = entry.value;

        final inv = await (db.select(db.invoices)
              ..where((t) => t.id.equals(invId)))
            .getSingleOrNull();
        if (inv != null) {
          double updatedPaid = (inv.receiptAmount ?? 0.0) - allocAmount;
          if (updatedPaid < 0) updatedPaid = 0;
          await (db.update(db.invoices)
                ..where((t) => t.id.equals(invId)))
              .write(InvoicesCompanion(
            receiptAmount: Value(updatedPaid),
          ));
        }
      }

      // 2. Soft-delete the receipt payment record
      await (db.update(db.receiptPayment)
            ..where((t) => t.id.equals(payment.id)))
          .write(ReceiptPaymentCompanion(
        rowDeleted: const Value(true),
        updatedAt: Value(DateTime.now()),
      ));
    });

    // Sync to Supabase
    final syncOp = SyncOp(
      tableName: 'receipt_payment',
      type: SyncType.update,
      description: 'Deleted receipt payment for ${widget.client.name ?? 'Client'}',
      data: {
        'id': payment.id,
        'firm_id': firmId,
        'row_deleted': true,
      },
    );

    if (!mounted) return;
    await LocalToCloud.syncData(
      context: context,
      ops: [syncOp],
      onPop: () {
        if (!mounted) return;
        ToastService.show(
          'Payment deleted successfully',
          type: ToastType.success,
        );
        setState(() {});
      },
    );
  }

  Future<void> _sendDeleteApproval(
    ReceiptPaymentData payment,
    Map<String, double> allocations,
    String firmId,
    dynamic user,
  ) async {
    final receiptData = <String, dynamic>{
      'id': payment.id,
      'payment_date': payment.paymentDate?.toIso8601String(),
      'transaction_type': payment.transactionType,
      'summary': payment.summary,
      'payment_amount': payment.paymentAmount,
      'payment_number': payment.paymentNumber,
      'client_id': payment.clientId,
      'per_invoice_payment': payment.perInvoicePayment,
      'firm_id': firmId,
      'row_deleted': true,
    };

    final description =
        'Receipt Payment Delete Request: ${widget.client.name ?? 'Client'}';

    final approvalOp = SyncOp(
      tableName: 'global_approval',
      type: SyncType.insert,
      description: 'Sent $description for approval',
      data: {
        'id': const Uuid().v4(),
        'description': description,
        'approval_type': 'Delete',
        'status': 'Pending',
        'action_by': user.id,
        'firm_id': firmId,
        'table_name': 'receipt_payment',
        'update_or_delete_row_id': payment.id,
        'old_data': jsonEncode(receiptData),
      },
    );

    final recipientIds = await getApprovalRecipients('accounts_receipts');
    if (!mounted) return;

    final ops = [approvalOp];
    if (recipientIds.isNotEmpty) {
      ops.add(
        SyncOp(
          tableName: 'notifications',
          type: SyncType.insert,
          description: 'Approval notification for receipt payment',
          data: {
            'id': const Uuid().v4(),
            'title': description,
            'text':
                'A request for "$description" has been submitted by ${user.name ?? 'Employee'}.',
            'route_page': 'notifications',
            'send_to': jsonEncode(recipientIds),
          },
        ),
      );
    }

    await LocalToCloud.syncData(
      context: context,
      ops: ops,
      onPop: () {
        if (!mounted) return;
        ToastService.show('Delete approval request sent successfully');
        setState(() {});
      },
    );
  }

  /// Builds a single payment row inside the Recived Payments card.
  /// Each row shows the payment date, payment number, transaction
  /// type, amount, and the adjusted invoices resolved from the
  /// `perInvoicePayment` JSON field.
  Widget _buildPaymentRow({
    required ReceiptPaymentData payment,
    required Map<String, Invoice> invoiceMap,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
    required bool isFirst,
    required bool isLast,
  }) {
    final currency = NumberFormat('#,##,###.##');
    final dateStr = payment.paymentDate != null
        ? DateFormat('dd MMM yyyy').format(payment.paymentDate!)
        : 'N/A';
    final amount = payment.paymentAmount ?? 0.0;
    final adjustedInvoices = _adjustedInvoiceNumbers(
      payment.perInvoicePayment,
      invoiceMap,
    );

    final isPending = _isPendingApproval(payment.id);

    final row = Padding(
      padding: EdgeInsets.symmetric(
          vertical: isFirst || isLast ? 4 : 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Payment Date & Number
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dateStr,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                if (payment.paymentNumber != null &&
                    payment.paymentNumber!.isNotEmpty)
                  Text(
                    payment.paymentNumber!,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                if (payment.transactionType != null &&
                    payment.transactionType!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      payment.transactionType!,
                      style: textTheme.bodySmall?.copyWith(
                        color: Colors.green,
                        fontWeight: FontWeight.w500,
                        fontSize: 10,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          // Adjusted Invoice
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Adjusted Invoice',
                  style: textTheme.bodySmall?.copyWith(
                    color: textTheme.bodySmall?.color
                        ?.withValues(alpha: 0.7),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                if (adjustedInvoices.isEmpty)
                  Text(
                    '—',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  )
                else
                  ...adjustedInvoices.map(
                    (invNum) => Padding(
                      padding:
                          const EdgeInsets.only(bottom: 2),
                      child: Text(
                        invNum,
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          // Amount
          Expanded(
            flex: 2,
            child: _buildAmountColumn(
              label: 'Amount',
              value:
                  '₹${currency.format(amount)}',
              color: Colors.green,
              textTheme: textTheme,
            ),
          ),
          // Edit & Delete buttons
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_canUpdate)
                IconButton(
                  onPressed: isPending
                      ? () => ToastService.show(
                            'Editing is restricted for this payment due to a pending approval request.',
                            type: ToastType.error,
                          )
                      : () {
                          final isNarrow =
                              MediaQuery.of(context).size.width < 600;
                          if (isNarrow) {
                            _showEditPaymentBottomSheet(payment);
                          } else {
                            _showEditPaymentDrawer(payment);
                          }
                        },
                  icon: Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: isPending
                        ? colorScheme.outline
                        : colorScheme.primary,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: isPending ? 'Pending Approval' : 'Edit',
                ),
              if (_canDelete)
                IconButton(
                  onPressed: isPending
                      ? () => ToastService.show(
                            'Deletion is restricted for this payment due to a pending approval request.',
                            type: ToastType.error,
                          )
                      : () => _deletePayment(payment),
                  icon: Icon(
                    Icons.delete_outline,
                    size: 18,
                    color: isPending
                        ? colorScheme.outline
                        : colorScheme.error,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: isPending ? 'Pending Approval' : 'Delete',
                ),
            ],
          ),
        ],
      ),
    );

    if (isLast) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        row,
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Divider(
            color: colorScheme.outline.withValues(alpha: 0.6),
            height: 1,
            thickness: 1,
          ),
        ),
      ],
    );
  }

  /// Parses the `perInvoicePayment` JSON and returns the list of
  /// invoice numbers by looking up each invoice ID in the provided
  /// invoice map.
  List<String> _adjustedInvoiceNumbers(
    String? perInvoicePayment,
    Map<String, Invoice> invoiceMap,
  ) {
    if (perInvoicePayment == null || perInvoicePayment.isEmpty) {
      return [];
    }
    try {
      final decoded = jsonDecode(perInvoicePayment);
      if (decoded is List) {
        return decoded
            .map((item) {
              if (item is Map) {
                final invoiceId = item['invoice_id'] as String?;
                return invoiceMap[invoiceId]?.invoiceNumber ?? 'Unknown';
              }
              return 'Unknown';
            })
            .toList();
      } else if (decoded is Map) {
        return decoded.keys
            .map((invoiceId) => invoiceMap[invoiceId]?.invoiceNumber ?? 'Unknown')
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Widget _buildAmountColumn({
    required String label,
    required String value,
    required Color color,
    required TextTheme textTheme,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: textTheme.bodySmall?.copyWith(
            color: textTheme.bodySmall?.color?.withValues(alpha: 0.7),
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _buildMetricCard({
    required String title,
    required double amount,
    required Color color,
    required IconData icon,
    required ColorScheme colorScheme,
    required TextTheme textTheme,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outline.withValues(alpha: 0.8)),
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
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '₹${NumberFormat('#,##,###.##').format(amount)}',
                  style: textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
